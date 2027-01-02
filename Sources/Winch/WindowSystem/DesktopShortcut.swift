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
            guard type == 0, number < DesktopShortcut.desktopCount else { return nil }
            number += 1
            if id == destination.id { return DesktopShortcut.firstDesktop + number - 1 }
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
        guard let carry = DockCarry() else { throw WinchError.desktopMoveBlocked("Dock window moves are unavailable.") }
        guard !CGEventSource.buttonState(.combinedSessionState, button: .left) else {
            throw WinchError.desktopMoveBlocked("Release the mouse button before moving the window.")
        }
        guard CGPreflightPostEventAccess() else {
            throw WinchError.desktopMoveBlocked("Permission to post events is required to switch Spaces.")
        }
        let id = Self.numberedShortcut(for: destination, in: initialDisplays)
        try DesktopShortcut.withShortcut(id, next: destination.steps > 0, in: skyLight) { (shortcut) throws(WinchError) in
            let route =
                try shortcut.numberedID == nil ? Self.shortcutRoute(from: source, to: destination, in: initialDisplays) : [destination]
            try carry.move(identity, from: source, through: route, focused: Desktop()?.focusedWindowIdentity) {
                (current, step) throws(WinchError) in
                let snapshot = displays()
                // Recheck the display, signed distance and Mission Control number before sending a key.
                guard (try? Self.moveDestination(.restore(step.id), from: current, in: snapshot)) == step,
                    shortcut.numberedID == Self.numberedShortcut(for: step, in: snapshot)
                else { throw WinchError.desktopMoveBlocked("The desktop order changed.") }
                guard desktopID(for: identity.id) == current else {
                    throw WinchError.desktopMoveBlocked("The carried window is no longer on the expected desktop.")
                }
                try shortcut.send(skyLight: skyLight)
                // Even a partial move needs one undo entry for the original Space.
                try confirmTransition(from: source, to: step, moving: identity.id, timeout: .milliseconds(1200)) { original in
                    if current == source { onMove(original) }
                }
            }
        }
    }
}

enum DesktopShortcut {
    case adjacent(next: Bool)
    case numbered(id: UInt32, key: CGKeyCode, flags: CGEventFlags)

    static let firstDesktop: UInt32 = 118
    static let desktopCount: UInt32 = 16
    private static let moveLeft: UInt32 = 79
    private static let moveRight: UInt32 = 81
    private typealias Enabled = @convention(c) (UInt32) -> Bool
    private typealias SetEnabled = @convention(c) (UInt32, Bool) -> Int32

    var numberedID: UInt32? {
        if case .numbered(let id, _, _) = self { return id }
        return nil
    }

    private var binding: (key: CGKeyCode, flags: CGEventFlags) {
        switch self {
        case .adjacent(let next):
            (CGKeyCode(next ? kVK_RightArrow : kVK_LeftArrow), [.maskControl, .maskNumericPad, .maskSecondaryFn])
        case .numbered(_, let key, let flags): (key, flags)
        }
    }

    // Only borrow the default Control–digit and Control–Option–digit bindings.
    var isDefaultNumbered: Bool {
        guard case .numbered(let id, let key, let flags) = self,
            (Self.firstDesktop..<(Self.firstDesktop + Self.desktopCount)).contains(id)
        else { return false }
        let digits = [
            kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
            kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9, kVK_ANSI_0,
        ]
        let index = Int(id - Self.firstDesktop)
        let expected: CGEventFlags = index < digits.count ? .maskControl : [.maskControl, .maskAlternate]
        return key == CGKeyCode(digits[index % digits.count]) && flags == expected
    }

    private static func readBinding(_ id: UInt32, in sky: SkyLight) -> (CGKeyCode, CGEventFlags)? {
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

    static func withShortcut(_ id: UInt32?, next: Bool, in sky: SkyLight, perform: (DesktopShortcut) throws(WinchError) -> Void)
        throws(WinchError)
    {
        let fallback = DesktopShortcut.adjacent(next: next)
        guard let id, let enabled = sky.symbol("SLSIsSymbolicHotKeyEnabled", Enabled.self),
            let (key, flags) = readBinding(id, in: sky),
            !flags.intersection([.maskControl, .maskAlternate, .maskCommand, .maskShift]).isEmpty
        else { return try perform(fallback) }
        let shortcut = DesktopShortcut.numbered(id: id, key: key, flags: flags)
        if enabled(id) { return try perform(shortcut) }
        guard shortcut.isDefaultNumbered, let set = sky.symbol("SLSSetSymbolicHotKeyEnabled", SetEnabled.self)
        else { return try perform(fallback) }
        try temporarilyEnable(
            set: { set(id, $0) == 0 }, enabled: { enabled(id) },
            warn: {
                let number = id - firstDesktop + 1
                let message = "Warning: Could not disable Switch to Desktop \(number). Check Mission Control settings.\n"
                try? FileHandle.standardError.write(contentsOf: Data(message.utf8))
            },
            perform: { (active) throws(WinchError) in try perform(active ? shortcut : fallback) })
    }

    // Cleanup must not turn a completed undo into a retry or mask the move's error.
    static func temporarilyEnable(
        set: (Bool) -> Bool, enabled: () -> Bool, warn: () -> Void,
        perform: (Bool) throws(WinchError) -> Void
    ) throws(WinchError) {
        guard set(true) else { return try perform(false) }
        defer { if !set(false) || enabled() { warn() } }
        try perform(enabled())
    }

    func matchesArrow(key: CGKeyCode, flags: CGEventFlags) -> Bool {
        key == binding.key && flags.subtracting([.maskNumericPad, .maskSecondaryFn]) == .maskControl
    }

    func keys() -> [CGEvent]? {
        let (key, flags) = binding
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
            let up = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false)
        else { return nil }
        for event in [down, up] {
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: Int64(WINCH_DESKTOP_SHORTCUT))
        }
        return [down, up]
    }

    @MainActor
    func send(skyLight: SkyLight) throws(WinchError) {
        if case .adjacent(let next) = self {
            let id = next ? Self.moveRight : Self.moveLeft
            guard let enabled = skyLight.symbol("SLSIsSymbolicHotKeyEnabled", Enabled.self), enabled(id),
                let (key, flags) = Self.readBinding(id, in: skyLight), matchesArrow(key: key, flags: flags)
            else {
                throw WinchError.desktopMoveBlocked(
                    "Enable Control–\(next ? "Right" : "Left") Arrow in Keyboard Shortcuts → Mission Control to move windows.")
            }
        }
        guard let keys = keys() else { throw WinchError.desktopMoveBlocked("Could not create the desktop move events.") }
        let keyEventSpacingMicroseconds: useconds_t = 3_000
        for event in keys {
            event.timestamp = DispatchTime.now().uptimeNanoseconds
            event.post(tap: .cghidEventTap)
            usleep(keyEventSpacingMicroseconds)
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
        let carryStartDelayMicroseconds: useconds_t = 10_000
        usleep(carryStartDelayMicroseconds)
        var current = source
        for step in route {
            try perform(current, step)
            current = step.id
        }
    }
}
