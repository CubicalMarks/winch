import AppKit

package struct Display {
    package let id: CGDirectDisplayID
    package let bounds, usable: CGRect

    static func ordered(_ screens: [Display], by ids: [CGDirectDisplayID]) -> [Display] {
        ids.compactMap { id in screens.first { $0.id == id } }
    }
}

package enum DisplayDestination: Equatable {
    case direction(Direction)
    case number(Int)

    // Numbered moves use the same tie breaker as list. Directions retain AppKit order.
    func resolve(from frame: CGRect, screens: [Display], ids: @autoclosure () -> [CGDirectDisplayID])
        throws(WinchError) -> (screens: [Display], index: Int?)
    {
        switch self {
        case .direction(let direction):
            return (screens, adjacentDisplay(to: frame, toward: direction, in: screens.map(\.bounds)))
        case .number(let number):
            let order = ids()
            let ordered = Display.ordered(screens, by: order)
            guard order.indices.contains(number - 1), let index = ordered.firstIndex(where: { $0.id == order[number - 1] })
            else { throw WinchError("No matching display.") }
            return (ordered, index)
        }
    }
}

extension Desktop {
    // Match by ID so an unrelated missing screen cannot renumber a destination.
    static func screensWithIDs() -> [(id: CGDirectDisplayID, bounds: CGRect, screen: NSScreen)] {
        NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return (number.uint32Value, CGDisplayBounds(number.uint32Value), screen)
        }
    }

    static func availableDisplays() -> [Display] {
        screensWithIDs().map { Display(id: $0.id, bounds: $0.bounds, usable: usableBounds(for: ($0.bounds, $0.screen))) }
    }

    package static func numberedDisplays() throws(WinchError) -> [Display] {
        let ids = activeDisplayIDs()
        guard !ids.isEmpty else { throw WinchError("No available displays.") }
        let result = Display.ordered(availableDisplays(), by: ids)
        guard result.count == ids.count else { throw WinchError("Could not match an active display.") }
        return result
    }
}

package struct DesktopInfo: Encodable {
    package let display: Int?
    package let desktop: Int
    package let id: UInt64
    package let active: Bool
    package let type: String
    package var shared: Bool { display == nil }

    package func encode(to encoder: Encoder) throws {
        enum Key: CodingKey { case display, desktop, id, active, type, shared }
        var row = encoder.container(keyedBy: Key.self)
        try row.encode(display, forKey: .display)
        try row.encode(desktop, forKey: .desktop)
        try row.encode(id, forKey: .id)
        try row.encode(active, forKey: .active)
        try row.encode(type, forKey: .type)
        try row.encode(shared, forKey: .shared)
    }
}

extension Spaces {
    static func spaceList(for id: CGDirectDisplayID, in snapshot: [[String: Any]], shared: Bool) -> [String: Any]? {
        if shared { return snapshot.count == 1 ? snapshot.first : nil }
        return snapshot.first { entry in
            guard let name = entry["Display Identifier"] as? String else { return false }
            return displayID(named: name) == id
        }
    }

    static func rows(in list: [String: Any], display: Int?) throws(WinchError) -> [DesktopInfo] {
        guard let current = currentDesktop(in: list), let entries = list["Spaces"] as? [[String: Any]],
            entries.contains(where: { $0["id64"] as? UInt64 == current })
        else { throw WinchError("Could not determine the active Space.") }
        var result: [DesktopInfo] = []
        for (index, entry) in entries.enumerated() {
            guard let id = entry["id64"] as? UInt64 else { throw WinchError("Missing Space ID.") }
            let type =
                switch entry["type"] as? Int {
                case 0: "regular"
                case 4: "fullscreen"
                case nil: "unknown"
                default: "other"
                }
            result.append(DesktopInfo(display: display, desktop: index + 1, id: id, active: id == current, type: type))
        }
        return result
    }

    // Display output can tolerate a missing Space list. Keep the indexes aligned with the screens.
    static func activeDesktops(in lists: [[String: Any]?], shared: Bool) -> [DesktopInfo?] {
        lists.enumerated().map { index, list in
            guard let list else { return nil }
            return try? rows(in: list, display: shared ? nil : index + 1).first(where: \.active)
        }
    }

    @MainActor
    package func activeDesktops(for ids: [CGDirectDisplayID]) -> [DesktopInfo?] {
        let snapshot = displays()
        let shared = !NSScreen.screensHaveSeparateSpaces
        return Self.activeDesktops(in: ids.map { Self.spaceList(for: $0, in: snapshot, shared: shared) }, shared: shared)
    }

    @MainActor
    package func desktops(display: Int? = nil) throws(WinchError) -> [DesktopInfo] {
        let ids = Desktop.activeDisplayIDs()
        guard !ids.isEmpty, (display ?? 1) <= ids.count else { throw WinchError("No matching display.") }
        let snapshot = displays()
        let shared = !NSScreen.screensHaveSeparateSpaces
        var result: [DesktopInfo] = []
        for (index, id) in ids.enumerated() where display == nil || index + 1 == display {
            guard let list = Self.spaceList(for: id, in: snapshot, shared: shared) else {
                throw WinchError("Could not locate Spaces for display \(index+1).")
            }
            result += try Self.rows(in: list, display: shared ? nil : index + 1)
            if shared { break }
        }
        return result
    }
}
