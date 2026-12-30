import AppKit
import CWinch
import Carbon

// macOS 27.3 rejects bridged window transfers. Carry the focused window with
// Mission Control's adjacent desktop shortcut until a direct move is available.
extension Spaces {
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
        let route = try Self.shortcutRoute(from: source, to: destination, in: initialDisplays)
        let shortcut = DesktopShortcut(next: destination.steps > 0)
        guard let carry = DockCarry() else { throw WinchError.desktopMoveBlocked("Dock window moves are unavailable.") }
        guard !CGEventSource.buttonState(.combinedSessionState, button: .left) else {
            throw WinchError.desktopMoveBlocked("Release the mouse button before moving the window.")
        }
        try carry.move(identity, from: source, through: route, focused: Desktop()?.focusedWindowIdentity) {
            (current, step) throws(WinchError) in
            let adjacent = try Self.moveDestination(.selection(shortcut.next ? .next : .previous), from: current, in: displays())
            guard adjacent == step else { throw WinchError.desktopMoveBlocked("The desktop order changed.") }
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

struct DesktopShortcut {
    let next: Bool
    private var arrow: CGKeyCode { CGKeyCode(next ? kVK_RightArrow : kVK_LeftArrow) }

    func matches(key: CGKeyCode, flags: CGEventFlags) -> Bool {
        key == arrow && flags.subtracting([.maskNumericPad, .maskSecondaryFn]) == .maskControl
    }

    private func enabled(in sky: SkyLight) -> Bool {
        typealias Enabled = @convention(c) (UInt32) -> Bool
        typealias Read =
            @convention(c) (UInt32, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt64>) -> Int32
        let shortcut: UInt32 = next ? 81 : 79
        var character: UInt16 = 0
        var key: UInt16 = 0
        var flags: UInt64 = 0
        guard let enabled = sky.symbol("SLSIsSymbolicHotKeyEnabled", Enabled.self), enabled(shortcut),
            let read = sky.symbol("SLSGetSymbolicHotKeyValue", Read.self),
            read(shortcut, &character, &key, &flags) == 0
        else { return false }
        return matches(key: key, flags: CGEventFlags(rawValue: flags))
    }

    func keys() -> [CGEvent]? {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: arrow, keyDown: true),
            let up = CGEvent(keyboardEventSource: nil, virtualKey: arrow, keyDown: false)
        else { return nil }
        for event in [down, up] {
            event.flags = [.maskControl, .maskNumericPad, .maskSecondaryFn]
            event.setIntegerValueField(.eventSourceUserData, value: Int64(WINCH_DESKTOP_SHORTCUT))
        }
        return [down, up]
    }

    @MainActor
    func send(skyLight: SkyLight) throws(WinchError) {
        guard CGPreflightPostEventAccess() else {
            throw WinchError.desktopMoveBlocked("Permission to post events is required to switch Spaces.")
        }
        guard enabled(in: skyLight) else {
            throw WinchError.desktopMoveBlocked(
                "Enable Control–\(next ? "Right" : "Left") Arrow in Keyboard Shortcuts → Mission Control to move windows.")
        }
        guard let keys = keys() else { throw WinchError.desktopMoveBlocked("Could not create the desktop move events.") }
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
