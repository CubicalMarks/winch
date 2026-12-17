@preconcurrency import ApplicationServices
import Foundation

struct HotkeyPresses {
    enum Decision: Equatable {
        case pass
        case consume
        case run(String)
    }

    let bindings: [Hotkey: String]
    private var consumedKeys: [CGKeyCode: (modifiers: CGEventFlags, command: String)] = [:]

    init(bindings: [Hotkey: String]) {
        self.bindings = bindings
    }

    mutating func keyDown(_ key: Hotkey, isRepeat: Bool) -> Decision {
        if isRepeat {
            guard let original = consumedKeys[key.keyCode] else { return .pass }
            return original.modifiers == key.modifiers ? .run(original.command) : .consume
        }
        guard let command = bindings[key] else {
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

    func run() throws {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        guard AXIsProcessTrustedWithOptions(options as CFDictionary) else {
            throw HotkeyError(Self.accessibilityMessage)
        }

        let events: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        guard
            let tap = CGEvent.tapCreate(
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
        else {
            if !CGPreflightListenEventAccess() {
                _ = CGRequestListenEventAccess()
                throw HotkeyError(
                    "Input Monitoring permission required. Grant it in System Settings → Privacy & Security → Input Monitoring, "
                        + "then run winch-hotkey again."
                )
            }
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

        CFRunLoopRun()
        if !AXIsProcessTrusted() {
            throw HotkeyError(Self.accessibilityMessage)
        }
    }

    private func handle(_ type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap, AXIsProcessTrusted() {
                CGEvent.tapEnable(tap: tap, enable: true)
            } else {
                CFRunLoopStop(CFRunLoopGetCurrent())
            }
            return Unmanaged.passUnretained(event)
        }

        let keyCode = CGKeyCode(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let decision: HotkeyPresses.Decision
        switch type {
        case .keyDown:
            let key = Hotkey(keyCode: keyCode, modifiers: event.flags)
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
