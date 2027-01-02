import AppKit
import ApplicationServices
import Darwin
import Foundation
import ObjectiveC

package enum SpaceSelection: Equatable {
    case previous
    case next
    case last
    case number(Int)
}

final class SkyLight {
    typealias Connection = @convention(c) () -> Int32
    private let handle: UnsafeMutableRawPointer

    init?() {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_LAZY | RTLD_LOCAL)
        else { return nil }
        self.handle = handle
    }

    deinit { dlclose(handle) }

    func symbol<T>(_ name: String, _ type: T.Type) -> T? {
        dlsym(handle, name).map { unsafeBitCast($0, to: type) }
    }
}

private typealias CopyDesktopLists = @convention(c) (Int32) -> Unmanaged<CFArray>?
private typealias CopyWindowDesktops = @convention(c) (Int32, UInt32, CFArray) -> Unmanaged<CFArray>?
private typealias ReadWindowOrdering = @convention(c) (Int32, CGWindowID, UnsafeMutablePointer<UInt8>) -> CGError

// SkyLight provides Space topology and window moves. Dock handles the actual
// transition so switching works independently of activation preferences.
package final class Spaces {
    struct Destination: Equatable {
        let id: UInt64
        let display: String
        let steps: Int
    }

    private let skyLight: SkyLight
    private let connection: Int32
    private let copyLists: CopyDesktopLists
    private let windowDesktops: CopyWindowDesktops
    private let readWindowOrdering: ReadWindowOrdering?
    private let inactive: Set<UInt64>
    private let numbers: [UInt64: Int]

    package init?() {
        guard let skyLight = SkyLight(),
            let connect = skyLight.symbol("SLSMainConnectionID", SkyLight.Connection.self),
            let copyLists = skyLight.symbol("SLSCopyManagedDisplaySpaces", CopyDesktopLists.self),
            let windowDesktops = skyLight.symbol("SLSCopySpacesForWindows", CopyWindowDesktops.self)
        else { return nil }
        let connection = connect()
        guard let displays = copyLists(connection)?.takeRetainedValue() as? [[String: Any]], !displays.isEmpty else { return nil }
        self.skyLight = skyLight
        self.connection = connection
        self.copyLists = copyLists
        self.windowDesktops = windowDesktops
        readWindowOrdering = skyLight.symbol("SLSWindowIsOrderedIn", ReadWindowOrdering.self)
        inactive = Self.inactiveDesktops(from: displays)
        numbers = Self.desktopNumbers(from: displays)
    }

    static func desktopNumbers(from displays: [[String: Any]]) -> [UInt64: Int] {
        var numbers: [UInt64: Int] = [:]
        for display in displays {
            for (index, id) in spaceIDs(in: display).enumerated() {
                guard let id else { continue }
                numbers[id] = index + 1
            }
        }
        return numbers
    }

    package func desktopID(for window: CGWindowID) -> UInt64? {
        let ids = desktopIDs(for: window)
        return ids.count == 1 ? ids.first : nil
    }

    func location(of window: CGWindowID) -> (number: Int?, inactive: Bool) {
        let ids = desktopIDs(for: window)
        let number = ids.count == 1 ? ids.first.flatMap { numbers[$0] } : nil
        return (number, !ids.isEmpty && ids.allSatisfy(inactive.contains))
    }

    package func inactiveLocation(of id: CGWindowID) -> (number: Int?, inactive: Bool) {
        guard !inactive.isEmpty else { return (nil, false) }
        return location(of: id)
    }

    func isWindowOnInactiveDesktop(_ id: CGWindowID) -> Bool {
        inactiveLocation(of: id).inactive
    }

    package func isWindowOrderedIn(_ id: CGWindowID) -> Bool? {
        var ordered: UInt8 = 0
        guard let readWindowOrdering, readWindowOrdering(connection, id, &ordered) == .success else { return nil }
        return ordered != 0
    }

    package func reveal(_ identity: WindowIdentity) -> Bool {
        do {
            try Self.withTransitionLock { () throws(WinchError) in
                let snapshot = displays()
                guard let destination = Self.destination(for: desktopIDs(for: identity.id), in: snapshot),
                    let display = snapshot.first(where: { $0["Display Identifier"] as? String == destination.display }),
                    let source = Self.currentDesktop(in: display)
                else {
                    throw WinchError("Could not find the selected window’s Space.")
                }
                try transition(from: source, to: destination)
            }
            return true
        } catch {
            return false
        }
    }

    @MainActor
    package func switchSpace(_ selection: SpaceSelection, display number: Int? = nil) throws(WinchError) {
        try Self.withTransitionLock { () throws(WinchError) in
            let snapshot = displays()
            let display: [String: Any]?
            if let number {
                let screens = Desktop.activeDisplayIDs()
                guard screens.indices.contains(number - 1) else { throw WinchError("No matching display.") }
                display = Self.spaceList(for: screens[number - 1], in: snapshot, shared: !NSScreen.screensHaveSeparateSpaces)
            } else {
                guard let pointer = CGEvent(source: nil)?.location else { throw WinchError("Could not read the pointer location.") }
                display =
                    snapshot.first { entry in
                        guard let name = entry["Display Identifier"] as? String, let screen = Self.displayID(named: name) else {
                            return false
                        }
                        return CGDisplayBounds(screen).contains(pointer)
                    } ?? (snapshot.count == 1 ? snapshot.first : nil)
            }
            guard let display, let source = Self.currentDesktop(in: display) else {
                throw WinchError("Could not find Spaces for the selected display.")
            }
            let history = selection == .last ? DesktopHistory.open()?.load() ?? [:] : [:]
            guard let destination = Self.destination(for: selection, on: display, history: history) else {
                throw WinchError("No matching Space on this display.")
            }
            try transition(from: source, to: destination)
        }
    }

    static func transferDelayMicroseconds(refreshRate: Double) -> useconds_t {
        // Wait one sixth of a frame, falling back to 2 ms for modes without a reported rate.
        guard refreshRate.isFinite, refreshRate >= 1 else { return 2_000 }
        return useconds_t((1_000_000 / refreshRate / 6).rounded())
    }

    private func transition(
        from source: UInt64, to destination: Destination, moving window: CGWindowID? = nil,
        beforeSwitch: () throws(WinchError) -> Void = {}, onMove: (UInt64) -> Void = { _ in }
    ) throws(WinchError) {
        guard destination.steps != 0 else { return }
        guard CGPreflightPostEventAccess() else { throw WinchError("Permission to post events is required to switch Spaces.") }
        try beforeSwitch()
        guard let screen = Self.displayID(named: destination.display), let pointer = CGEvent(source: nil)?.location else {
            throw WinchError("Could not locate the target display.")
        }

        let bounds = CGDisplayBounds(screen)
        let movePointer = !bounds.contains(pointer)
        if movePointer {
            guard CGWarpMouseCursorPosition(CGPoint(x: bounds.midX, y: bounds.midY)) == .success else {
                throw WinchError("Could not direct the switch gesture to the target display.")
            }
        }
        defer {
            if movePointer { CGWarpMouseCursorPosition(pointer) }
        }

        // Prepare the move before switching so an unavailable bridge leaves the desktop unchanged.
        let transfer: (() -> Void)? = if let window { try prepareTransfer(window, to: destination.id) } else { nil }
        let refreshRate = transfer == nil ? 0 : (CGDisplayCopyDisplayMode(screen)?.refreshRate ?? 0)
        guard postDesktopSwipes(steps: destination.steps, movingWindow: transfer != nil) else {
            throw WinchError("Could not send the Space switch gesture.")
        }
        if let transfer {
            usleep(Self.transferDelayMicroseconds(refreshRate: refreshRate))
            transfer()
        }

        try confirmTransition(from: source, to: destination, moving: window, onMove: onMove)
    }

    func confirmTransition(
        from source: UInt64, to destination: Destination, moving window: CGWindowID?,
        timeout: Duration = .milliseconds(700), onMove: (UInt64) -> Void
    ) throws(WinchError) {
        let switchPollInterval: TimeInterval = 0.02
        let transferPollInterval: TimeInterval = 0.001
        var moved = window == nil
        var recordedMove = false
        var arrived = false
        _ = confirmAccessibilityChange(
            timeout: timeout, interval: window == nil ? switchPollInterval : transferPollInterval, processEvents: true
        ) {
            if let window {
                moved = desktopIDs(for: window) == [destination.id]
                // Record undo once, even if a later membership read fails while waiting for the switch.
                if moved && !recordedMove {
                    onMove(source)
                    recordedMove = true
                }
            }
            arrived = displays().contains {
                $0["Display Identifier"] as? String == destination.display
                    && Self.currentDesktop(in: $0) == destination.id
            }
            return moved && arrived
        }
        if arrived { DesktopHistory.open()?.record(source, on: destination.display) }
        guard moved else { throw WinchError("macOS did not confirm the window’s desktop move.") }
        guard arrived else { throw WinchError("macOS did not confirm the requested Space.") }
    }

    static func withTransitionLock(
        at path: String? = lockPath(named: "winch-space-transition.lock"),
        waitForLock: Duration = .seconds(2),
        _ run: () throws(WinchError) -> Void
    ) throws(WinchError) {
        guard let path else {
            throw WinchError("Could not locate the Space transition lock.")
        }
        let lock = open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard lock >= 0 else { throw WinchError("Could not open the Space transition lock.") }
        defer { close(lock) }
        // A second press needs to resolve its destination after the first switch completes.
        let deadline = ContinuousClock.now + waitForLock
        while flock(lock, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EINTR else { throw WinchError("Could not acquire the Space transition lock.") }
            guard ContinuousClock.now < deadline else { throw WinchError("The previous Space transition did not finish in time.") }
            Thread.sleep(forTimeInterval: 0.005)
        }
        try run()
    }

    func displays() -> [[String: Any]] {
        copyLists(connection)?.takeRetainedValue() as? [[String: Any]] ?? []
    }

    private func desktopIDs(for window: CGWindowID) -> Set<UInt64> {
        let ids = [NSNumber(value: window)] as CFArray
        // The mask includes user, fullscreen, and system-managed Spaces.
        let result = windowDesktops(connection, 7, ids)?.takeRetainedValue() as? [UInt64] ?? []
        return Set(result)
    }

    static func inactiveDesktops(from displays: [[String: Any]]) -> Set<UInt64> {
        let active = Set(displays.compactMap(currentDesktop(in:)))
        return Set(displays.flatMap { spaceIDs(in: $0).compactMap { $0 } }).subtracting(active)
    }

    static func destination(for spaces: Set<UInt64>, in displays: [[String: Any]]) -> Destination? {
        var candidates: [Destination] = []
        for display in displays {
            guard let name = display["Display Identifier"] as? String, let current = currentDesktop(in: display) else { continue }
            let order = desktopOrder(in: display)
            guard let start = order.firstIndex(of: current) else { continue }
            for (index, id) in order.enumerated() where spaces.contains(id) {
                candidates.append(Destination(id: id, display: name, steps: index - start))
            }
        }
        return candidates.min { abs($0.steps) < abs($1.steps) }
    }

    static func destination(for selection: SpaceSelection, on display: [String: Any], history: [String: UInt64] = [:]) -> Destination? {
        guard let name = display["Display Identifier"] as? String, let current = currentDesktop(in: display) else { return nil }
        let order = desktopOrder(in: display)
        guard let start = order.firstIndex(of: current) else { return nil }

        let target: Int
        switch selection {
        case .previous: target = max(0, start - 1)
        case .next: target = min(order.count - 1, start + 1)
        case .last: target = history[name].flatMap { order.firstIndex(of: $0) } ?? start
        case .number(let number):
            guard number > 0 else { return nil }
            target = number - 1
        }
        guard order.indices.contains(target) else { return nil }
        return Destination(id: order[target], display: name, steps: target - start)
    }

    static func currentDesktop(in display: [String: Any]) -> UInt64? {
        (display["Current Space"] as? [String: Any])?["id64"] as? UInt64
    }

    private static func spaceIDs(in display: [String: Any]) -> [UInt64?] {
        (display["Spaces"] as? [[String: Any]] ?? []).map { $0["id64"] as? UInt64 }
    }

    private static func desktopOrder(in display: [String: Any]) -> [UInt64] {
        // Skipping a missing ID would change both desktop numbers and swipe distances.
        let ids = spaceIDs(in: display)
        return ids.contains(nil) ? [] : ids.compactMap { $0 }
    }

    static func displayID(named name: String) -> CGDirectDisplayID? {
        if name == "Main" { return CGMainDisplayID() }
        guard let uuid = CFUUIDCreateFromString(nil, name as CFString) else { return nil }
        let display = CGDisplayGetDisplayIDFromUUID(uuid)
        return display == kCGNullDirectDisplay ? nil : display
    }
}

extension Spaces {
    private func postDesktopSwipes(steps: Int, movingWindow: Bool) -> Bool {
        let events: (began: CGEvent, ended: CGEvent)?
        if #available(macOS 27, *) {
            let natural = UserDefaults.standard.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true
            events = skyLight.hidSwipe(next: steps > 0, natural: natural)
        } else {
            events = Self.legacySwipe(next: steps > 0)
        }
        guard let events else { return false }
        let finalSwipeHoldMicroseconds: useconds_t = 30_000
        let count = abs(steps)
        for index in 0..<count {
            events.began.post(tap: .cgSessionEventTap)
            // Hold only the final swipe to reduce flashes of the original desktop.
            if movingWindow && index == count - 1 { usleep(finalSwipeHoldMicroseconds) }
            events.ended.post(tap: .cgSessionEventTap)
        }
        return true
    }

    // macOS 26 reads the Dock swipe directly from CGEvent fields.
    private static func legacySwipe(next: Bool) -> (CGEvent, CGEvent)? {
        guard let event = CGEvent(source: nil),
            let type = CGEventField(rawValue: 55),
            let gesture = CGEventField(rawValue: 110),
            let axis = CGEventField(rawValue: 123),
            let progress = CGEventField(rawValue: 124),
            let speed = CGEventField(rawValue: 129),
            let phase = CGEventField(rawValue: 132)
        else { return nil }

        let direction: Double = next ? 1 : -1
        event.flags = []
        event.setIntegerValueField(type, value: 30)
        event.setIntegerValueField(gesture, value: 23)
        event.setIntegerValueField(axis, value: 1)
        event.setDoubleValueField(progress, value: direction)
        event.setDoubleValueField(speed, value: direction * 9_999)
        event.setIntegerValueField(phase, value: 1)
        guard let end = event.copy() else { return nil }
        end.setIntegerValueField(phase, value: 4)
        return (event, end)
    }
}

extension Spaces {
    enum MoveTarget {
        case selection(SpaceSelection)
        case restore(UInt64)
    }

    static func moveDestination(_ target: MoveTarget, from source: UInt64, in displays: [[String: Any]], requireActive: Bool = true)
        throws(WinchError) -> Destination
    {
        guard
            let display = displays.first(where: { requireActive ? currentDesktop(in: $0) == source : spaceIDs(in: $0).contains(source) }
            ),
            let name = display["Display Identifier"] as? String,
            let list = display["Spaces"] as? [[String: Any]],
            let start = list.firstIndex(where: { $0["id64"] as? UInt64 == source }),
            list[start]["type"] as? Int == 0
        else { throw WinchError("The window must be on an eligible regular desktop.") }

        let index: Int
        switch target {
        case .selection(.previous), .selection(.next):
            let step: Int
            if case .selection(.next) = target { step = 1 } else { step = -1 }
            var candidate = start + step
            while list.indices.contains(candidate), list[candidate]["type"] as? Int != 0 { candidate += step }
            index = list.indices.contains(candidate) ? candidate : start
        case .selection(.last): throw WinchError("Last is only available for desktop switching.")
        case .selection(.number(let number)):
            guard number > 0, number <= list.count else { throw WinchError("No matching Space on this display.") }
            index = number - 1
        case .restore(let id):
            guard let match = list.firstIndex(where: { $0["id64"] as? UInt64 == id }) else {
                throw WinchError("The original desktop is no longer on this display.")
            }
            index = match
        }
        guard list[index]["type"] as? Int == 0, let id = list[index]["id64"] as? UInt64 else {
            throw WinchError("Windows can only be moved to regular desktops.")
        }
        return Destination(id: id, display: name, steps: index - start)
    }

    // Ask SkyLight’s window manager bridge to move the window asynchronously.
    // The initializer takes a scalar Space ID, so NSObject.perform cannot call it.
    private func prepareTransfer(_ window: CGWindowID, to id: UInt64) throws(WinchError) -> () -> Void {
        typealias Initialize = @convention(c) (Unmanaged<AnyObject>, Selector, NSArray, UInt64) -> Unmanaged<NSObject>?
        let initialize = NSSelectorFromString("initWithWindows:spaceID:")
        let perform = NSSelectorFromString("performWithWMBridgeDelegate")
        guard let cls = NSClassFromString("SLSBridgedMoveWindowsToManagedSpaceOperation"),
            let method = class_getInstanceMethod(cls, initialize),
            class_getInstanceMethod(cls, perform) != nil,
            let instance = class_createInstance(cls, 0) as? NSObject
        else { throw WinchError("Moving windows between desktops is unavailable on this macOS version.") }
        let create = unsafeBitCast(method_getImplementation(method), to: Initialize.self)
        guard let operation = create(.passRetained(instance), initialize, [NSNumber(value: window)], id)?.takeRetainedValue() else {
            throw WinchError("Could not request the desktop move.")
        }
        return { _ = operation.perform(perform) }
    }

    // The caller holds the transition lock from focus validation through the switch.
    @MainActor
    func moveLocked(_ identity: WindowIdentity, in desktop: Desktop, to target: MoveTarget, onMove: (UInt64) -> Void = { _ in })
        throws(WinchError)
    {
        guard let source = desktopID(for: identity.id) else {
            throw WinchError("The window must belong to exactly one desktop.")
        }
        let displays = displays()
        let destination = try Self.moveDestination(target, from: source, in: displays, requireActive: desktop.selection == nil)
        guard destination.id != source else { return }
        // ID-directed transfers must leave the current Space in place for the next window.
        if desktop.selection != nil {
            if #available(macOS 27.3, *) {
                throw WinchError.desktopMoveBlocked(
                    "On macOS 27.3 or later, move the focused window without -id, -alias or piped IDs.")
            }
            let transfer = try prepareTransfer(identity.id, to: destination.id)
            guard desktop.targetIsCurrent(identity) else { throw WinchError.focusChangedBeforeMove }
            transfer()
            guard
                confirmAccessibilityChange(
                    timeout: .milliseconds(700), processEvents: true,
                    {
                        desktopIDs(for: identity.id) == [destination.id]
                    })
            else { throw WinchError("macOS did not confirm the window’s desktop move.") }
            onMove(source)
            return
        }
        guard let window = desktop.focusedWindow else { throw WinchError("No focused window to move.") }
        var overlay: NSPanel?
        defer { overlay?.orderOut(nil) }
        if #available(macOS 27.3, *) {
            try moveWithShortcut(identity, from: source, to: destination, in: displays, skyLight: skyLight, onMove: onMove)
        } else {
            // Start capture before the event permission check. Keep the snapshot stationary
            // across Spaces until the real window has moved and regained focus.
            let snapshot = window.frame.flatMap { WindowSnapshot(bounds: $0) }
            try transition(
                from: source, to: destination, moving: identity.id,
                beforeSwitch: { () throws(WinchError) in
                    overlay = snapshot?.show(over: identity, acrossSpaces: true)
                    // A displayed snapshot has already verified focus after capture.
                    if overlay == nil, Desktop()?.focusedWindowIdentity != identity {
                        throw WinchError.focusChangedBeforeMove
                    }
                }, onMove: onMove)
        }
        guard desktop.focus(window, for: identity.pid, timeout: Desktop.directFocusTimeout, visibleTarget: identity) else {
            throw WinchError("The window moved, but macOS did not restore focus.")
        }
    }
}

extension Desktop {
    package static func moveToDesktop(_ selection: SpaceSelection, target: Desktop? = nil) throws(WinchError) {
        var followError: WinchError?
        // Drop repeats before sampling focus while another command is switching Spaces.
        try withWindowHistory(skipIfBusy: target == nil) { (history) throws(WinchError) in
            guard let desktop = target ?? Desktop(), let identity = desktop.targetIdentity else {
                throw WinchError("No window to move.")
            }
            guard let frame = desktop.targetWindow?.frame ?? desktop.selection.flatMap({ desktop.serverWindow($0.identity)?.frame })
            else { throw WinchError("Could not read the window’s bounds.") }
            guard let spaces = Spaces() else { throw WinchError("Could not read desktops.") }
            // Save undo even when the move succeeds but following the window fails.
            do throws(WinchError) {
                try Spaces.withTransitionLock { () throws(WinchError) in
                    guard desktop.targetIsCurrent(identity) else {
                        throw WinchError.focusChangedBeforeMove
                    }
                    try spaces.moveLocked(identity, in: desktop, to: .selection(selection)) { source in
                        history.recordFrame(frame, desktopID: source, for: identity)
                    }
                }
            } catch {
                followError = error
            }
        }
        if let followError { throw followError }
    }
}
