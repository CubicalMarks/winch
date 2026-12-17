import ApplicationServices
import Darwin
import Foundation
import Winch

enum SwitchDesktopScope: String {
    case all
    case current
    case screen
}

private typealias WindowServerConnection = @convention(c) () -> Int32
private typealias CopyDesktopLists = @convention(c) (Int32) -> Unmanaged<CFArray>?
private typealias CopyWindowDesktops = @convention(c) (Int32, UInt32, CFArray) -> Unmanaged<CFArray>?
private typealias ReadWindowOrdering = @convention(c) (Int32, CGWindowID, UnsafeMutablePointer<UInt8>) -> CGError

// SkyLight provides the read-only Space topology. Dock handles the actual
// transition so switching works independently of activation preferences.
final class SwitchDesktops {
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

    init?() {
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

    func windowsOnOtherDesktops(in windows: [Window], excluding visible: [Window]) -> [Window] {
        let visibleIDs = Set(visible.map(\.id))
        return windows.filter { window in
            !visibleIDs.contains(window.id) && isWindowOnInactiveDesktop(window.id)
        }
    }

    func isWindowOnInactiveDesktop(_ id: CGWindowID) -> Bool {
        guard !inactive.isEmpty else { return false }
        let spaces = desktopIDs(for: id)
        return !spaces.isEmpty && spaces.allSatisfy(inactive.contains)
    }

    func isWindowOrderedIn(_ id: CGWindowID) -> Bool? {
        var ordered: UInt8 = 0
        guard let readWindowOrdering, readWindowOrdering(connection, id, &ordered) == .success else { return nil }
        return ordered != 0
    }

    func reveal(_ identity: WindowIdentity) -> Bool {
        guard let destination = Self.destination(for: desktopIDs(for: identity.id), in: displays()) else { return false }
        if destination.steps == 0 { return true }
        guard CGPreflightPostEventAccess(),
            let screen = Self.displayID(named: destination.display),
            let pointer = CGEvent(source: nil)?.location
        else { return false }

        let bounds = CGDisplayBounds(screen)
        let movePointer = !bounds.contains(pointer)
        if movePointer {
            guard CGWarpMouseCursorPosition(CGPoint(x: bounds.midX, y: bounds.midY)) == .success else { return false }
        }
        defer {
            if movePointer { CGWarpMouseCursorPosition(pointer) }
        }

        guard postDesktopSwipes(steps: destination.steps) else { return false }
        return confirmAccessibilityChange(timeout: .milliseconds(700), interval: 0.02, processEvents: true) {
            displays().contains {
                $0["Display Identifier"] as? String == destination.display
                    && Self.currentDesktop(in: $0) == destination.id
            }
        }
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
