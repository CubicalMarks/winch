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
        _ identity: WindowIdentity, window: AccessibleWindow, from source: UInt64, to destination: Destination,
        in initialDisplays: [[String: Any]], skyLight: SkyLight, onMove: (UInt64) -> Void
    ) throws(WinchError) {
        let route = try Self.shortcutRoute(from: source, to: destination, in: initialDisplays)
        let shortcut = DesktopShortcut(next: destination.steps > 0)
        var current = source
        for step in route {
            let adjacent = try Self.moveDestination(.selection(shortcut.next ? .next : .previous), from: current, in: displays())
            guard adjacent == step, desktopID(for: identity.id) == current else { throw WinchError.focusChangedBeforeMove }
            try shortcut.send(to: window, identity: identity, skyLight: skyLight)
            // Even a partial move needs one undo entry for the original Space.
            try confirmTransition(from: source, to: step, moving: identity.id, timeout: .milliseconds(1200)) { original in
                if current == source { onMove(original) }
            }
            current = step.id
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
            @convention(c) (UInt32, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt32>) -> Int32
        let shortcut: UInt32 = next ? 81 : 79
        var character: UInt16 = 0
        var key: UInt16 = 0
        var flags: UInt32 = 0
        guard let enabled = sky.symbol("SLSIsSymbolicHotKeyEnabled", Enabled.self), enabled(shortcut),
            let read = sky.symbol("SLSGetSymbolicHotKeyValue", Read.self),
            read(shortcut, &character, &key, &flags) == 0
        else { return false }
        return matches(key: key, flags: CGEventFlags(rawValue: UInt64(flags)))
    }

    // Only accept bare window or toolbar surfaces, never a button, tab or text field.
    private func isTitlePoint(_ point: CGPoint, system: AXUIElement, id: CGWindowID) -> Bool {
        var hit: AXUIElement?
        var actions: CFArray?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success, let hit,
            let role: String = accessibilityAttribute(hit, kAXRoleAttribute),
            role == kAXWindowRole || role == kAXToolbarRole,
            AXUIElementCopyActionNames(hit, &actions) == .success,
            let names = actions as? [String], !names.contains(kAXPressAction)
        else { return false }
        let owner: AXUIElement = accessibilityAttribute(hit, kAXWindowAttribute) ?? hit
        return AccessibleWindow(owner).id == id
    }

    private func titlePoint(_ frame: CGRect, system: AXUIElement, id: CGWindowID) -> CGPoint? {
        for y in [14.0, 7.0, 22.0] {
            for fraction in [0.5, 0.75, 0.25, 0.9, 0.35, 0.65] {
                let p = CGPoint(x: frame.minX + frame.width * fraction, y: frame.minY + y)
                if frame.contains(p), p.x >= frame.minX + 80, p.x < frame.maxX - 12,
                    isTitlePoint(p, system: system, id: id)
                {
                    return p
                }
            }
        }
        return nil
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

    private static let modifiers: [(CGEventFlags, [Int])] = [
        (.maskControl, [kVK_Control, kVK_RightControl]),
        (.maskAlternate, [kVK_Option, kVK_RightOption]),
        (.maskCommand, [kVK_Command, kVK_RightCommand]),
        (.maskShift, [kVK_Shift, kVK_RightShift]),
        (.maskSecondaryFn, [kVK_Function]),
    ]

    // The session may still reflect the synthetic arrow. Restore only keys held at mouse-up.
    static func releaseFlags(_ flags: CGEventFlags, isDown: (Int) -> Bool) -> CGEventFlags {
        var held = flags.intersection(.maskAlphaShift)
        for (flag, keys) in modifiers where keys.contains(where: isDown) { held.insert(flag) }
        return held
    }

    @MainActor
    func send(to window: AccessibleWindow, identity: WindowIdentity, skyLight: SkyLight) throws(WinchError) {
        guard CGPreflightPostEventAccess() else {
            throw WinchError.desktopMoveBlocked("Permission to post events is required to switch Spaces.")
        }
        guard enabled(in: skyLight) else {
            throw WinchError.desktopMoveBlocked(
                "Enable Control–\(next ? "Right" : "Left") Arrow in Keyboard Shortcuts → Mission Control to move windows.")
        }
        let system = AXUIElementCreateSystemWide()
        guard let frame = window.frame, let point = titlePoint(frame, system: system, id: identity.id) else {
            throw WinchError.desktopMoveBlocked("Could not find a clear title bar to move the window.")
        }
        guard let keys = keys(), let pointer = CGEvent(source: nil)?.location,
            let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
            let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
        else { throw WinchError.desktopMoveBlocked("Could not create the desktop move events.") }
        for event in [down, up] {
            event.flags = []
            event.setIntegerValueField(.mouseEventClickState, value: 1)
        }
        guard Desktop()?.focusedWindowIdentity == identity, window.frame == frame,
            isTitlePoint(point, system: system, id: identity.id), !CGEventSource.buttonState(.combinedSessionState, button: .left)
        else { throw WinchError.focusChangedBeforeMove }

        let hidden = CGDisplayHideCursor(CGMainDisplayID()) == .success
        down.post(tap: .cgSessionEventTap)
        defer {
            let location = CGEvent(source: nil)?.location ?? point
            up.location = location
            up.flags = Self.releaseFlags(CGEventSource.flagsState(.hidSystemState)) {
                CGEventSource.keyState(.hidSystemState, key: CGKeyCode($0))
            }
            up.post(tap: .cgSessionEventTap)
            usleep(5_000)
            if hypot(location.x - point.x, location.y - point.y) < 3, CGEvent(source: nil)?.location == location {
                CGWarpMouseCursorPosition(pointer)
            }
            if hidden { CGDisplayShowCursor(CGMainDisplayID()) }
        }
        usleep(10_000)
        guard CGEventSource.buttonState(.combinedSessionState, button: .left) else {
            throw WinchError.desktopMoveBlocked("Could not hold the window’s title bar.")
        }
        for event in keys {
            event.timestamp = DispatchTime.now().uptimeNanoseconds
            event.post(tap: .cghidEventTap)
            usleep(3_000)
        }
    }
}
