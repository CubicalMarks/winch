@preconcurrency import ApplicationServices
import CWinch
import Carbon
import Foundation
import Winch
import WinchOutput

struct HotkeyPresses {
    enum Decision: Equatable {
        case pass
        case consume
        case run(String)
    }

    var bindings: [Hotkey: String]
    var paused = false {
        didSet {
            consumedKeys.removeAll()
            fnDown = false
        }
    }
    private var fnDown = false
    private var consumedKeys: [CGKeyCode: (modifiers: CGEventFlags, command: String)] = [:]

    init(bindings: [Hotkey: String]) {
        self.bindings = bindings
    }

    mutating func flagsChanged(keyCode: CGKeyCode, flags: CGEventFlags) {
        // Arrow and function keys can carry the function flag on their own.
        // Track the Fn key itself so Control–Arrow stays available to macOS.
        if !paused, keyCode == CGKeyCode(kVK_Function) {
            fnDown = flags.contains(.maskSecondaryFn)
        }
    }

    func eventKey(keyCode: CGKeyCode, flags: CGEventFlags) -> Hotkey {
        var modifiers = flags.subtracting(.maskSecondaryFn)
        if fnDown { modifiers.insert(.maskSecondaryFn) }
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

    mutating func decision(for event: CGEvent, key: Hotkey, isRepeat: Bool) -> Decision {
        // A synthetic arrow must not replace the physical press that triggered it.
        if event.getIntegerValueField(.eventSourceUserData) == Int64(WINCH_DESKTOP_SHORTCUT) { return .pass }
        switch event.type {
        case .keyDown: return keyDown(key, isRepeat: isRepeat)
        case .keyUp: return keyUp(key.keyCode)
        default: return .pass
        }
    }

    mutating func keyDown(_ key: Hotkey, isRepeat: Bool) -> Decision {
        guard !paused else { return .pass }
        if isRepeat {
            guard let original = consumedKeys[key.keyCode] else { return .pass }
            // Keep the press captured through key-up, even if a reload changed its binding.
            guard original.modifiers == key.modifiers, command(for: key) == original.command else { return .consume }
            return .run(original.command)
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

enum HotkeyPermission: String, LocalizedError {
    case accessibility = "Accessibility"
    case inputMonitoring = "Input Monitoring"

    var errorDescription: String? {
        let pane = self == .accessibility ? accessibilityPane : rawValue
        return "\(rawValue) permission required. Grant it in System Settings → Privacy & Security → \(pane)."
    }

    var granted: Bool {
        switch self {
        case .accessibility: AXIsProcessTrusted()
        case .inputMonitoring: CGPreflightListenEventAccess()
        }
    }

    static func missing(requiresInputMonitoring: Bool) -> Self? {
        if !Self.accessibility.granted { return .accessibility }
        if requiresInputMonitoring && !Self.inputMonitoring.granted { return .inputMonitoring }
        return nil
    }

    func request() {
        switch self {
        case .accessibility:
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
            _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
        case .inputMonitoring:
            _ = CGRequestListenEventAccess()
        }
    }
}

final class HotkeyListener {
    @MainActor private var tracker: FocusTracker?

    @MainActor func setTracking(_ enabled: Bool) {
        guard enabled != (tracker != nil) else { return }
        tracker?.stop()
        tracker = enabled ? FocusTracker() : nil
    }

    private var presses: HotkeyPresses
    var paused: Bool {
        get { presses.paused }
        set { presses.paused = newValue }
    }

    func reload(_ bindings: [Hotkey: String]) {
        presses.bindings = bindings
    }

    private var tap: CFMachPort?
    private var interrupted: (@MainActor () -> Void)?
    private let watch: (@MainActor (CGEventType, Hotkey, Bool) -> Bool)?
    private let commandQueue = DispatchQueue(label: "winch-hotkey.commands", qos: .userInteractive)

    init(bindings: [Hotkey: String]) {
        watch = nil
        presses = HotkeyPresses(bindings: bindings)
    }

    init(watch: @escaping @MainActor (CGEventType, Hotkey, Bool) -> Bool) {
        self.watch = watch
        presses = HotkeyPresses(bindings: [:])
    }

    // Inline recording shares the editor’s run loop. It must never stop it.
    @MainActor
    func startRecording(interrupted: @escaping @MainActor () -> Void) throws {
        self.interrupted = interrupted
        try installTap()
    }

    @MainActor
    func consumeLocalKey(_ event: CGEvent) -> Bool {
        guard interrupted != nil, event.type == .keyDown || event.type == .keyUp else { return false }
        return handle(event.type, event: event) == nil
    }

    func stop() {
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        interrupted = nil
    }

    deinit { stop() }

    private func installTap() throws {
        guard HotkeyPermission.accessibility.granted else { throw HotkeyPermission.accessibility }

        var events: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        // A live reload can add Fn bindings without replacing the tap.
        events |= 1 << CGEventType.flagsChanged.rawValue
        if watch != nil { events |= 1 << CGEventType.leftMouseDown.rawValue }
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
        guard let tap = makeTap() else {
            if let missing = HotkeyPermission.missing(requiresInputMonitoring: true) { throw missing }
            throw HotkeyError("Could not start the keyboard event tap. Run winch-hotkey in a logged-in macOS desktop session.")
        }

        guard let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            CFMachPortInvalidate(tap)
            throw HotkeyError("Could not attach the keyboard event tap to the run loop.")
        }

        self.tap = tap
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
    }

    @MainActor func run(
        onInterrupt: @escaping @MainActor () -> Void = { CFRunLoopStop(CFRunLoopGetCurrent()) }, loop: () -> Void = CFRunLoopRun
    )
        throws
    {
        try installTap()
        defer { stop() }
        let runLoop = CFRunLoopGetCurrent()
        // Detach the active filter even if macOS stops sending events after revocation.
        let hadInputAccess = HotkeyPermission.inputMonitoring.granted
        let permissionCheck = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + 1, 1, 0, 0) { _ in
            if HotkeyPermission.missing(requiresInputMonitoring: hadInputAccess) != nil { MainActor.assumeIsolated { onInterrupt() } }
        }
        CFRunLoopAddTimer(runLoop, permissionCheck, .commonModes)
        defer { CFRunLoopTimerInvalidate(permissionCheck) }

        defer { setTracking(false) }
        loop()
        if let missing = HotkeyPermission.missing(requiresInputMonitoring: hadInputAccess) { throw missing }
    }

    private func handle(_ type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let interrupted {
                MainActor.assumeIsolated { interrupted() }
            } else if let tap, HotkeyPermission.accessibility.granted {
                presses.flagsChanged(keyCode: CGKeyCode(kVK_Function), flags: [])
                CGEvent.tapEnable(tap: tap, enable: true)
            } else {
                CFRunLoopStop(CFRunLoopGetCurrent())
            }
            return Unmanaged.passUnretained(event)
        }

        let keyCode = CGKeyCode(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let isRepeat = type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        if type == .flagsChanged { presses.flagsChanged(keyCode: keyCode, flags: event.flags) }
        let key = presses.eventKey(keyCode: keyCode, flags: event.flags)
        if let watch {
            let consumed = MainActor.assumeIsolated { watch(type, key, isRepeat) }
            return consumed ? nil : Unmanaged.passUnretained(event)
        }

        switch presses.decision(for: event, key: key, isRepeat: isRepeat) {
        case .pass: return Unmanaged.passUnretained(event)
        case .consume: return nil
        case .run(let command):
            commandQueue.async { Self.launch(command, isRepeat: isRepeat) }
            return nil
        }
    }

    static func commandEnvironment(_ environment: [String: String], isRepeat: Bool = false) -> [String: String] {
        var child = environment
        child["WINCH_HOTKEY_REPEAT"] = isRepeat ? "1" : nil
        if child.removeValue(forKey: "WINCH_READY_FILE") != nil {
            child["WINCH_HOTKEY_LOG"] = "1"
        }
        return child
    }

    private static func launch(_ command: String, isRepeat: Bool) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.environment = commandEnvironment(ProcessInfo.processInfo.environment, isRepeat: isRepeat)
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            reportHotkeyError("Could not launch /bin/sh: \(error.localizedDescription)")
        }
    }
}
