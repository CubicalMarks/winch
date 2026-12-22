import AppKit
import Carbon
import SwiftUI

// A draft may appear before the window has keyboard focus. Only its first
// activation can start recording automatically, even if capture is cancelled.
struct ShortcutAutoStart {
    private var attempted = false

    mutating func take(isNew: Bool, active: Bool, windowFocused: Bool) -> Bool {
        guard isNew, !attempted, active, windowFocused else { return false }
        attempted = true
        return true
    }
}

struct ShortcutCapture {
    private(set) var keys = WatchedKeys()

    enum Result: Equatable {
        case pass, consume, cancel
        case accept(Hotkey)
    }

    mutating func receive(_ type: CGEventType, key: Hotkey, isRepeat: Bool) -> Result {
        if type == .keyDown && keys.pressed {
            return key.keyCode == kVK_Escape && key.modifiers.isEmpty && !isRepeat ? .cancel : .consume
        }
        switch keys.inspect(type, key: key, isRepeat: isRepeat) {
        case .pass: return .pass
        case .finish: return .cancel
        case .show: return .consume
        case .consume:
            if type == .keyUp, let pressed = keys.key, pressed.keyCode == key.keyCode { return .accept(pressed) }
            return .consume
        }
    }
}

@MainActor
final class ShortcutRecorder: ObservableObject {
    @Published private(set) var capture: ShortcutCapture?
    private var listener: HotkeyListener?
    private var localMonitor: Any?
    private weak var window: NSWindow?

    func start(accept: @escaping (Hotkey) -> Void) throws {
        guard capture == nil, let window = NSApp.keyWindow, NSApp.isActive else { return }
        let listener = HotkeyListener { [weak self] type, key, isRepeat in
            guard let self, capture != nil else { return false }
            guard isFocused, type != .leftMouseDown else {
                stop()
                return false
            }
            switch capture?.receive(type, key: key, isRepeat: isRepeat) {
            case .pass, nil: return false
            case .consume: break
            case .cancel: stop()
            case .accept(let pressed):
                stop()
                accept(pressed)
            }
            return true
        }
        try listener.startRecording { [weak self] in self?.stop() }
        self.window = window
        self.listener = listener
        capture = ShortcutCapture()
        // The session tap consumes physical keys before AppKit sees them. Some
        // input tools send events straight to the focused application instead.
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .leftMouseDown, .rightMouseDown, .otherMouseDown]) {
            [weak self] event in
            guard let self else { return event }
            guard event.type == .keyDown || event.type == .keyUp, let cgEvent = event.cgEvent else {
                stop()
                return event
            }
            return self.listener?.consumeLocalKey(cgEvent) == true ? nil : event
        }
    }

    private var isFocused: Bool { NSApp.isActive && window?.isKeyWindow == true }

    func checkAccess() async {
        let hadInputAccess = HotkeyPermission.inputMonitoring.granted
        while capture != nil {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            if !isFocused || !HotkeyPermission.accessibility.granted || (hadInputAccess && !HotkeyPermission.inputMonitoring.granted) {
                stop()
                return
            }
        }
    }

    func stop() {
        guard listener != nil else { return }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        localMonitor = nil
        listener?.stop()
        listener = nil
        window = nil
        capture = nil
    }
}
