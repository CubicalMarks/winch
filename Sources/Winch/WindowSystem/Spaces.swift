import ApplicationServices
import Darwin
import Foundation
import ObjectiveC

package enum SpaceSelection: Equatable {
    case previous
    case next
    case number(Int)
}

private typealias WindowServerConnection = @convention(c) () -> Int32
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

    private let skyLight: UnsafeMutableRawPointer
    private let connection: Int32
    private let copyLists: CopyDesktopLists
    private let windowDesktops: CopyWindowDesktops
    private let readWindowOrdering: ReadWindowOrdering?
    private let inactive: Set<UInt64>

    package init?() {
        guard let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_LAZY | RTLD_LOCAL)
        else { return nil }
        guard let connectSymbol = dlsym(skyLight, "SLSMainConnectionID"),
            let listSymbol = dlsym(skyLight, "SLSCopyManagedDisplaySpaces"),
            let membershipSymbol = dlsym(skyLight, "SLSCopySpacesForWindows")
        else {
            dlclose(skyLight)
            return nil
        }
        let connection = unsafeBitCast(connectSymbol, to: WindowServerConnection.self)()
        let copyLists = unsafeBitCast(listSymbol, to: CopyDesktopLists.self)
        guard let displays = copyLists(connection)?.takeRetainedValue() as? [[String: Any]], !displays.isEmpty else {
            dlclose(skyLight)
            return nil
        }
        self.skyLight = skyLight
        self.connection = connection
        self.copyLists = copyLists
        windowDesktops = unsafeBitCast(membershipSymbol, to: CopyWindowDesktops.self)
        readWindowOrdering = dlsym(skyLight, "SLSWindowIsOrderedIn").map { unsafeBitCast($0, to: ReadWindowOrdering.self) }
        inactive = Self.inactiveDesktops(from: displays)
    }

    deinit {
        dlclose(skyLight)
    }

    package func windowsOnOtherDesktops(in windows: [Window], excluding visible: [Window]) -> [Window] {
        let visibleIDs = Set(visible.map(\.id))
        return windows.filter { window in
            !visibleIDs.contains(window.id) && isWindowOnInactiveDesktop(window.id)
        }
    }

    package func isWindowOnInactiveDesktop(_ id: CGWindowID) -> Bool {
        guard !inactive.isEmpty else { return false }
        let spaces = desktopIDs(for: id)
        return !spaces.isEmpty && spaces.allSatisfy(inactive.contains)
    }

    package func isWindowOrderedIn(_ id: CGWindowID) -> Bool? {
        var ordered: UInt8 = 0
        guard let readWindowOrdering, readWindowOrdering(connection, id, &ordered) == .success else { return nil }
        return ordered != 0
    }

    package func reveal(_ identity: WindowIdentity) -> Bool {
        do {
            try Self.withTransitionLock { () throws(WinchError) in
                guard let destination = Self.destination(for: desktopIDs(for: identity.id), in: displays()) else {
                    throw WinchError("Could not find the selected window’s Space.")
                }
                try transition(to: destination)
            }
            return true
        } catch {
            return false
        }
    }

    package func switchSpace(_ selection: SpaceSelection) throws(WinchError) {
        try Self.withTransitionLock { () throws(WinchError) in
            guard let pointer = CGEvent(source: nil)?.location else {
                throw WinchError("Could not read the pointer location.")
            }
            let displays = displays()
            let display =
                displays.first { entry in
                    guard let name = entry["Display Identifier"] as? String, let screen = Self.displayID(named: name) else { return false }
                    return CGDisplayBounds(screen).contains(pointer)
                } ?? (displays.count == 1 ? displays.first : nil)
            guard let display else { throw WinchError("Could not find Spaces for the display under the pointer.") }
            guard let destination = Self.destination(for: selection, on: display) else {
                throw WinchError("No matching Space on this display.")
            }
            try transition(to: destination)
        }
    }

    private func transition(to destination: Destination) throws(WinchError) {
        if destination.steps == 0 { return }
        guard CGPreflightPostEventAccess() else { throw WinchError("Permission to post events is required to switch Spaces.") }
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

        guard postDesktopSwipes(steps: destination.steps) else { throw WinchError("Could not send the Space switch gesture.") }
        let reachedDestination = confirmAccessibilityChange(timeout: .milliseconds(700), interval: 0.02, processEvents: true) {
            displays().contains {
                $0["Display Identifier"] as? String == destination.display
                    && Self.currentDesktop(in: $0) == destination.id
            }
        }
        guard reachedDestination else { throw WinchError("macOS did not confirm the requested Space.") }
    }

    static func withTransitionLock<T>(
        at path: String? = lockPath(named: "winch-space-transition.lock"),
        _ run: () throws(WinchError) -> T
    ) throws(WinchError) -> T {
        guard let path else {
            throw WinchError("Could not locate the Space transition lock.")
        }
        let lock = open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard lock >= 0 else { throw WinchError("Could not open the Space transition lock.") }
        defer { close(lock) }
        // A second press needs to resolve its destination after the first switch completes.
        while flock(lock, LOCK_EX) != 0 {
            guard errno == EINTR else { throw WinchError("Could not acquire the Space transition lock.") }
        }
        return try run()
    }

    private func displays() -> [[String: Any]] {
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
        return Set(displays.flatMap(desktopOrder(in:))).subtracting(active)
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

    static func destination(for selection: SpaceSelection, on display: [String: Any]) -> Destination? {
        guard let name = display["Display Identifier"] as? String, let current = currentDesktop(in: display) else { return nil }
        let order = desktopOrder(in: display)
        guard let start = order.firstIndex(of: current) else { return nil }

        let target: Int
        switch selection {
        case .previous: target = max(0, start - 1)
        case .next: target = min(order.count - 1, start + 1)
        case .number(let number):
            guard number > 0 else { return nil }
            target = number - 1
        }
        guard order.indices.contains(target) else { return nil }
        return Destination(id: order[target], display: name, steps: target - start)
    }

    private static func currentDesktop(in display: [String: Any]) -> UInt64? {
        (display["Current Space"] as? [String: Any])?["id64"] as? UInt64
    }

    private static func desktopOrder(in display: [String: Any]) -> [UInt64] {
        (display["Spaces"] as? [[String: Any]] ?? []).compactMap { $0["id64"] as? UInt64 }
    }

    private static func displayID(named name: String) -> CGDirectDisplayID? {
        if name == "Main" { return CGMainDisplayID() }
        guard let uuid = CFUUIDCreateFromString(nil, name as CFString) else { return nil }
        let display = CGDisplayGetDisplayIDFromUUID(uuid)
        return display == kCGNullDirectDisplay ? nil : display
    }
}

// Dock's horizontal swipe record follows the same Space switching path as the
// trackpad. Protocol fields are documented by yabai's gesture implementation.
private func postDesktopSwipes(steps: Int) -> Bool {
    guard let event = CGEvent(source: nil),
        let type = CGEventField(rawValue: 55),
        let gesture = CGEventField(rawValue: 110),
        let axis = CGEventField(rawValue: 123),
        let progress = CGEventField(rawValue: 124),
        let speed = CGEventField(rawValue: 129),
        let phase = CGEventField(rawValue: 132)
    else { return false }

    let direction: Double = steps > 0 ? 1 : -1
    event.flags = []
    event.setIntegerValueField(type, value: 30)
    event.setIntegerValueField(gesture, value: 23)
    event.setIntegerValueField(axis, value: 1)
    event.setDoubleValueField(progress, value: direction)
    event.setDoubleValueField(speed, value: direction * 9_999)
    for _ in 0..<abs(steps) {
        for phaseValue: Int64 in [1, 4] {
            event.setIntegerValueField(phase, value: phaseValue)
            event.post(tap: .cgSessionEventTap)
        }
    }
    return true
}

extension Spaces {
    enum MoveTarget {
        case selection(SpaceSelection)
        case restore(UInt64, display: String? = nil)
    }

    // A missing Space on one display is not proof of deletion. Require two complete,
    // consistent reads and keep the entry if the original display is disconnected.
    private static func desktopInventory(_ displays: [[String: Any]]) -> [String: [UInt64]]? {
        var inventory: [String: [UInt64]] = [:]
        var seen = Set<UInt64>()
        for display in displays {
            guard let name = display["Display Identifier"] as? String, !name.isEmpty, inventory[name] == nil,
                let list = display["Spaces"] as? [[String: Any]], let current = currentDesktop(in: display)
            else { return nil }
            let ids = desktopOrder(in: display)
            guard ids.count == list.count, ids.contains(current), ids.allSatisfy({ $0 != 0 && seen.insert($0).inserted }) else {
                return nil
            }
            inventory[name] = ids
        }
        return inventory.isEmpty ? nil : inventory
    }

    // Only a confirmed obsolete restore returns nil. All uncertain failures are retryable.
    static func moveDestination(
        _ target: MoveTarget, from source: UInt64, in displays: [[String: Any]], confirm: () -> [[String: Any]] = { [] }
    ) throws(WinchError) -> Destination? {
        guard let display = displays.first(where: { currentDesktop(in: $0) == source }),
            let name = display["Display Identifier"] as? String,
            let list = display["Spaces"] as? [[String: Any]],
            let start = list.firstIndex(where: { $0["id64"] as? UInt64 == source }),
            list[start]["type"] as? Int == 0
        else { throw WinchError("The focused window must be on a regular active desktop.") }

        let index: Int
        switch target {
        case .selection(.previous), .selection(.next):
            let step: Int
            if case .selection(.next) = target { step = 1 } else { step = -1 }
            var candidate = start + step
            while list.indices.contains(candidate), list[candidate]["type"] as? Int != 0 { candidate += step }
            index = list.indices.contains(candidate) ? candidate : start
        case .selection(.number(let number)):
            guard number > 0, number <= list.count else { throw WinchError("No matching Space on this display.") }
            index = number - 1
        case .restore(let id, let originalDisplay):
            guard let match = list.firstIndex(where: { $0["id64"] as? UInt64 == id }) else {
                guard let inventory = desktopInventory(displays) else { throw WinchError("Could not read all desktops.") }
                guard !inventory.values.contains(where: { $0.contains(id) }) else {
                    throw WinchError("The original desktop is on another display.")
                }
                // Older history entries only recorded a Space ID.
                guard inventory[originalDisplay ?? name] != nil else { throw WinchError("The original display is unavailable.") }
                let latest = confirm()
                guard desktopInventory(latest) == inventory, latest.contains(where: { currentDesktop(in: $0) == source }) else {
                    throw WinchError("The desktop list changed during undo. Try again.")
                }
                return nil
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
    private func transfer(_ window: CGWindowID, to id: UInt64) throws(WinchError) {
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
        operation.perform(perform)
    }

    @MainActor
    func move(_ identity: WindowIdentity, to target: MoveTarget, onMove: (UInt64, String) -> Void = { _, _ in }) throws(WinchError)
        -> WindowHistory.RestoreOutcome
    {
        try Self.withTransitionLock { () throws(WinchError) -> WindowHistory.RestoreOutcome in
            guard let desktop = Desktop(), desktop.focusedWindowIdentity == identity, let window = desktop.focusedWindow else {
                throw WinchError("The focused window changed before the move.")
            }
            let membership = desktopIDs(for: identity.id)
            guard membership.count == 1, let source = membership.first else {
                throw WinchError("The focused window must belong to exactly one desktop.")
            }
            guard let destination = try Self.moveDestination(target, from: source, in: displays(), confirm: displays) else {
                return .obsolete
            }
            guard destination.id != source else { return .applied }
            guard CGPreflightPostEventAccess() else { throw WinchError("Permission to post events is required to switch Spaces.") }
            try transfer(identity.id, to: destination.id)
            guard
                confirmAccessibilityChange(
                    timeout: .milliseconds(700), processEvents: true, { desktopIDs(for: identity.id) == [destination.id] })
            else {
                throw WinchError("macOS did not confirm the window’s desktop move.")
            }
            onMove(source, destination.display)
            // The move may itself switch Spaces or change Mission Control ordering.
            guard let arrival = Self.destination(for: [destination.id], in: displays()) else {
                throw WinchError("The window moved, but its destination desktop disappeared.")
            }
            try transition(to: arrival)
            guard desktop.focus(window, for: identity.pid, timeout: .milliseconds(300), visibleTarget: identity) else {
                throw WinchError("The window moved, but macOS did not restore focus.")
            }
            return .applied
        }
    }
}

extension Desktop {
    package func moveToDesktop(_ selection: SpaceSelection) throws(WinchError) {
        var followError: WinchError?
        try withFocusedWindow(missingWindow: "No focused window to move.") { (_, frame, _, identity, history) throws(WinchError) in
            guard let identity, let spaces = Spaces() else { throw WinchError("Could not identify the focused window’s desktop.") }
            // Save undo even when the move succeeds but following the window fails.
            do throws(WinchError) {
                _ = try spaces.move(identity, to: .selection(selection)) { source, display in
                    history.recordFrame(frame, desktopID: source, display: display, for: identity)
                }
            } catch {
                followError = error
            }
        }
        if let followError { throw followError }
    }
}
