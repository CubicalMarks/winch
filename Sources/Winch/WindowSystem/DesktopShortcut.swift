import AppKit
import CWinch
import Carbon

// macOS 27.3 rejects bridged window transfers. Carry the focused window with
// Mission Control shortcuts. Unlike Winch, Mission Control skips full-screen Spaces.
extension Spaces {
    static func numberedShortcut(for destination: Destination, in displays: [[String: Any]]) -> UInt32? {
        // Keep adjacent moves on the tested arrow path. Numbering across displays is ambiguous.
        guard abs(destination.steps) > 1, displays.count == 1,
            let list = displays[0]["Spaces"] as? [[String: Any]]
        else { return nil }
        var number: UInt32 = 0
        for space in list {
            guard let type = space["type"] as? Int, let id = space["id64"] as? UInt64 else { return nil }
            if type == 4 { continue }
            guard type == 0, number < 16 else { return nil }
            number += 1
            if id == destination.id { return 118 + number - 1 }
        }
        return nil
    }

    static func shortcutRoute(from source: UInt64, to destination: Destination, in displays: [[String: Any]]) throws(WinchError)
        -> [Destination]
    {
        let direction: SpaceSelection = destination.steps > 0 ? .next : .previous
        var route: [Destination] = []
        var current = source
        for _ in 0..<abs(destination.steps) {
            let step = try moveDestination(.selection(direction), from: current, in: displays, requireActive: false)
            guard abs(step.steps) == 1, step.display == destination.display else {
                throw WinchError.desktopMoveBlocked("Cannot carry a window across a full-screen Space.")
            }
            route.append(step)
            current = step.id
        }
        guard current == destination.id else { throw WinchError.desktopMoveBlocked("The desktop order changed.") }
        return route
    }

    @MainActor
    func moveWithShortcut(
        _ identity: WindowIdentity, from source: UInt64, to destination: Destination,
        in initialDisplays: [[String: Any]], skyLight: SkyLight, onMove: (UInt64) -> Void
    ) throws(WinchError) {
        let shortcut = DesktopShortcut(next: destination.steps > 0)
        guard let carry = DockCarry() else { throw WinchError.desktopMoveBlocked("Dock window moves are unavailable.") }
        guard !CGEventSource.buttonState(.combinedSessionState, button: .left) else {
            throw WinchError.desktopMoveBlocked("Release the mouse button before moving the window.")
        }
        guard CGPreflightPostEventAccess() else {
            throw WinchError.desktopMoveBlocked("Permission to post events is required to switch Spaces.")
        }
        let id = Self.numberedShortcut(for: destination, in: initialDisplays)
        try DesktopShortcut.withNumbered(id, in: skyLight) { (direct) throws(WinchError) in
            let route = try direct == nil ? Self.shortcutRoute(from: source, to: destination, in: initialDisplays) : [destination]
            try carry.move(identity, from: source, through: route, focused: Desktop()?.focusedWindowIdentity) {
                (current, step) throws(WinchError) in
                let snapshot = displays()
                let target: MoveTarget = direct == nil ? .selection(shortcut.next ? .next : .previous) : .restore(step.id)
                guard try Self.moveDestination(target, from: current, in: snapshot) == step,
                    direct == nil || Self.numberedShortcut(for: step, in: snapshot) == direct?.id
                else { throw WinchError.desktopMoveBlocked("The desktop order changed.") }
                guard desktopID(for: identity.id) == current else {
                    throw WinchError.desktopMoveBlocked("The carried window is no longer on the expected desktop.")
                }
                try shortcut.send(skyLight: skyLight, direct: direct)
                // Even a partial move needs one undo entry for the original Space.
                try confirmTransition(from: source, to: step, moving: identity.id, timeout: .milliseconds(1200)) { original in
                    if current == source { onMove(original) }
                }
            }
        }
    }
}

struct DesktopShortcut {
    let next: Bool
    private var arrow: CGKeyCode { CGKeyCode(next ? kVK_RightArrow : kVK_LeftArrow) }

    func matches(key: CGKeyCode, flags: CGEventFlags) -> Bool {
        key == arrow && flags.subtracting([.maskNumericPad, .maskSecondaryFn]) == .maskControl
    }

    typealias Enabled = @convention(c) (UInt32) -> Bool
    typealias SetEnabled = @convention(c) (UInt32, Bool) -> Int32

    struct Numbered {
        let id: UInt32
        let key: CGKeyCode
        let flags: CGEventFlags

        func temporarilyEnable(set: (Bool) -> Bool, enabled: () -> Bool, perform: (Numbered?) throws(WinchError) -> Void) throws(WinchError)
        {
            guard set(true) else { return try perform(nil) }
            var failure: WinchError?
            do { try perform(enabled() ? self : nil) } catch { failure = error }
            guard set(false), !enabled() else {
                throw WinchError.desktopMoveBlocked(
                    "Check Mission Control settings. Winch could not disable Switch to Desktop \(id - 117).")
            }
            if let failure { throw failure }
        }
    }

    private static func binding(_ id: UInt32, in sky: SkyLight) -> (CGKeyCode, CGEventFlags)? {
        typealias Read =
            @convention(c) (UInt32, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt64>) -> Int32
        var character: UInt16 = 0
        var key: UInt16 = 0
        var flags: UInt64 = 0
        guard let read = sky.symbol("SLSGetSymbolicHotKeyValue", Read.self),
            read(id, &character, &key, &flags) == 0, key < 128
        else { return nil }
        return (key, CGEventFlags(rawValue: flags))
    }

    static func withNumbered(_ id: UInt32?, in sky: SkyLight, perform: (Numbered?) throws(WinchError) -> Void) throws(WinchError) {
        guard let id, let enabled = sky.symbol("SLSIsSymbolicHotKeyEnabled", Enabled.self),
            let (key, flags) = binding(id, in: sky),
            !flags.intersection([.maskControl, .maskAlternate, .maskCommand, .maskShift]).isEmpty
        else { return try perform(nil) }
        let direct = Numbered(id: id, key: key, flags: flags)
        if enabled(id) { return try perform(direct) }
        guard let set = sky.symbol("SLSSetSymbolicHotKeyEnabled", SetEnabled.self) else { return try perform(nil) }
        try direct.temporarilyEnable(set: { set(id, $0) == 0 }, enabled: { enabled(id) }, perform: perform)
    }

    private func enabled(in sky: SkyLight) -> Bool {
        let id: UInt32 = next ? 81 : 79
        guard let enabled = sky.symbol("SLSIsSymbolicHotKeyEnabled", Enabled.self), enabled(id),
            let (key, flags) = Self.binding(id, in: sky)
        else { return false }
        return matches(key: key, flags: flags)
    }

    func keys(direct: Numbered? = nil) -> [CGEvent]? {
        let key = direct?.key ?? arrow
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
            let up = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false)
        else { return nil }
        for event in [down, up] {
            event.flags = direct?.flags ?? [.maskControl, .maskNumericPad, .maskSecondaryFn]
            event.setIntegerValueField(.eventSourceUserData, value: Int64(WINCH_DESKTOP_SHORTCUT))
        }
        return [down, up]
    }

    @MainActor
    func send(skyLight: SkyLight, direct: Numbered?) throws(WinchError) {
        guard direct != nil || enabled(in: skyLight) else {
            throw WinchError.desktopMoveBlocked(
                "Enable Control–\(next ? "Right" : "Left") Arrow in Keyboard Shortcuts → Mission Control to move windows.")
        }
        guard let keys = keys(direct: direct) else { throw WinchError.desktopMoveBlocked("Could not create the desktop move events.") }
        for event in keys {
            event.timestamp = DispatchTime.now().uptimeNanoseconds
            event.post(tap: .cghidEventTap)
            usleep(3_000)
        }
    }
}

// The Dock carries this window through keyboard switches and ignores swipes until released.
// See https://github.com/y3owk1n/mimi/pull/469.
struct DockCarry {
    let send: (Int32, CGWindowID) -> Void

    init(send: @escaping (Int32, CGWindowID) -> Void) { self.send = send }

    init?() {
        typealias Message = @convention(c) (Int32, CGWindowID) -> Void
        guard let process = dlopen(nil, RTLD_LAZY) else { return nil }
        defer { dlclose(process) }
        guard let symbol = dlsym(process, "CoreDockSendDragWindowMessage") else { return nil }
        self.send = unsafeBitCast(symbol, to: Message.self)
    }

    func move(
        _ window: WindowIdentity, from source: UInt64, through route: [Spaces.Destination], focused: WindowIdentity?,
        perform: (UInt64, Spaces.Destination) throws(WinchError) -> Void
    ) throws(WinchError) {
        // Intermediate desktops can activate another app. The Dock keeps carrying the original ID.
        guard focused == window else { throw WinchError.focusChangedBeforeMove }
        let id = window.id
        let start: Int32 = 1
        let end: Int32 = 2
        send(end, 0)  // Clear a stale hold left by a killed command.
        send(start, id)
        defer { send(end, id) }
        usleep(10_000)
        var current = source
        for step in route {
            try perform(current, step)
            current = step.id
        }
    }
}
