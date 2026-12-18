@preconcurrency import ApplicationServices
import Carbon
import Foundation

struct HotkeyPresses {
    enum Decision: Equatable {
        case pass
        case consume
        case run(String)
    }

    let bindings: [Hotkey: String]
    let usesFn: Bool
    private var fnDown = false
    private var consumedKeys: [CGKeyCode: (modifiers: CGEventFlags, command: String)] = [:]

    init(bindings: [Hotkey: String]) {
        self.bindings = bindings
        usesFn = bindings.keys.contains { $0.modifiers.contains(.maskSecondaryFn) }
    }

    mutating func flagsChanged(keyCode: CGKeyCode, flags: CGEventFlags) {
        // Arrow and function keys can carry the function flag on their own.
        // Track the Fn key itself so Control–Arrow stays available to macOS.
        if keyCode == CGKeyCode(kVK_Function) {
            fnDown = flags.contains(.maskSecondaryFn)
        }
    }

    func eventKey(keyCode: CGKeyCode, flags: CGEventFlags) -> Hotkey {
        var modifiers = flags.subtracting(.maskSecondaryFn)
        if usesFn && fnDown { modifiers.insert(.maskSecondaryFn) }
        return Hotkey(keyCode: keyCode, modifiers: modifiers)
    }

    private func command(for key: Hotkey) -> String? {
        if let command = bindings[key] { return command }
        guard key.modifiers.contains(.maskSecondaryFn) else { return nil }
        // Some keyboards send navigation key codes for Fn–Arrow. Keep the
        // original code for repeat and release tracking.
        let arrow: Int
        switch Int(key.keyCode) {
        case kVK_Home: arrow = kVK_LeftArrow
        case kVK_End: arrow = kVK_RightArrow
        case kVK_PageUp: arrow = kVK_UpArrow
        case kVK_PageDown: arrow = kVK_DownArrow
        default: return nil
        }
        return bindings[Hotkey(keyCode: CGKeyCode(arrow), modifiers: key.modifiers)]
    }

    mutating func keyDown(_ key: Hotkey, isRepeat: Bool) -> Decision {
        if isRepeat {
            guard let original = consumedKeys[key.keyCode] else { return .pass }
            return original.modifiers == key.modifiers ? .run(original.command) : .consume
        }
        guard let command = command(for: key) else {
            // A key release can be missed while the tap is disabled.
            consumedKeys.removeValue(forKey: key.keyCode)
            return .pass
        }
        consumedKeys[key.keyCode] = (key.modifiers, command)
        return .run(command)
    }

    mutating func keyUp(_ code: CGKeyCode) -> Decision {
        consumedKeys.removeValue(forKey: code) == nil ? .pass : .consume
    }
}

final class HotkeyListener {
    private static let accessibilityMessage =
        "Accessibility permission required. Grant it in System Settings → Privacy & Security → Accessibility, then run winch-hotkey again."

    private var presses: HotkeyPresses
    private var tap: CFMachPort?
    private let commandQueue = DispatchQueue(label: "winch-hotkey.commands", qos: .userInteractive)

    init(bindings: [Hotkey: String]) {
        presses = HotkeyPresses(bindings: bindings)
    }

    // Give the user time to approve a login agent without requiring a restart.
    // Foreground invocations still report missing permissions immediately.
    private func waitForPermission(_ granted: () -> Bool) -> Bool {
        guard ProcessInfo.processInfo.environment["WINCH_READY_FILE"] != nil else { return false }
        for _ in 0..<120 {
            if granted() { return true }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return granted()
    }

    func run() throws {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        guard AXIsProcessTrustedWithOptions(options as CFDictionary) || waitForPermission({ AXIsProcessTrusted() }) else {
            throw HotkeyError(Self.accessibilityMessage)
        }

        var events: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        if presses.usesFn { events |= 1 << CGEventType.flagsChanged.rawValue }
        func makeTap() -> CFMachPort? {
            CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: events,
                callback: { _, type, event, context in
                    guard let context else { return Unmanaged.passUnretained(event) }
                    return Unmanaged<HotkeyListener>.fromOpaque(context).takeUnretainedValue().handle(type, event: event)
                },
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            )
        }
        var candidate = makeTap()
        if candidate == nil && !CGPreflightListenEventAccess() {
            if CGRequestListenEventAccess() || waitForPermission({ CGPreflightListenEventAccess() }) {
                candidate = makeTap()
            } else {
                throw HotkeyError(
                    "Input Monitoring permission required. Grant it in System Settings → Privacy & Security → Input Monitoring, "
                        + "then run winch-hotkey again."
                )
            }
        }
        guard let tap = candidate else {
            throw HotkeyError("Could not start the keyboard event tap. Run winch-hotkey in a logged-in macOS desktop session.")
        }
        defer { CFMachPortInvalidate(tap) }

        guard let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            throw HotkeyError("Could not attach the keyboard event tap to the run loop.")
        }

        self.tap = tap
        let runLoop = CFRunLoopGetCurrent()
        // Detach the active filter even if macOS stops sending events after revocation.
        let permissionCheck = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + 1, 1, 0, 0) { _ in
            if !AXIsProcessTrusted() { CFRunLoopStop(CFRunLoopGetCurrent()) }
        }
        CFRunLoopAddSource(runLoop, source, .commonModes)
        CFRunLoopAddTimer(runLoop, permissionCheck, .commonModes)
        defer {
            CFRunLoopTimerInvalidate(permissionCheck)
            CFRunLoopRemoveSource(runLoop, source, .commonModes)
            self.tap = nil
        }

        // Setup matches this PID against launchd before reporting that shortcuts work.
        if let file = ProcessInfo.processInfo.environment["WINCH_READY_FILE"] {
            try? String(getpid()).write(toFile: file, atomically: true, encoding: .utf8)
        }
        CFRunLoopRun()
        if !AXIsProcessTrusted() {
            throw HotkeyError(Self.accessibilityMessage)
        }
    }

    private func handle(_ type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap, AXIsProcessTrusted() {
                presses.flagsChanged(keyCode: CGKeyCode(kVK_Function), flags: [])
                CGEvent.tapEnable(tap: tap, enable: true)
            } else {
                CFRunLoopStop(CFRunLoopGetCurrent())
            }
            return Unmanaged.passUnretained(event)
        }

        let keyCode = CGKeyCode(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let decision: HotkeyPresses.Decision
        switch type {
        case .flagsChanged:
            presses.flagsChanged(keyCode: keyCode, flags: event.flags)
            return Unmanaged.passUnretained(event)
        case .keyDown:
            let key = presses.eventKey(keyCode: keyCode, flags: event.flags)
            decision = presses.keyDown(key, isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
        case .keyUp:
            decision = presses.keyUp(keyCode)
        default:
            return Unmanaged.passUnretained(event)
        }
        switch decision {
        case .pass:
            return Unmanaged.passUnretained(event)
        case .consume:
            return nil
        case .run(let command):
            commandQueue.async { Self.launch(command) }
            return nil
        }
    }

    private static func launch(_ command: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            FileHandle.standardError.write(Data("winch-hotkey: Could not launch /bin/sh: \(error.localizedDescription)\n".utf8))
        }
    }
}
