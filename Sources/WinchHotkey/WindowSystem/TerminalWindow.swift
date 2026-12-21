import ApplicationServices
import Foundation

struct TerminalWindow {
    private let original: AXUIElement
    private let focusedWindow: () -> AXUIElement?

    init?(pid: pid_t) {
        let app = AXUIElementCreateApplication(pid)
        // Avoid holding up the event tap if the terminal stops responding.
        AXUIElementSetMessagingTimeout(app, 0.025)
        self.init {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
                let value, CFGetTypeID(value) == AXUIElementGetTypeID()
            else { return nil }
            return (value as! AXUIElement)
        }
    }

    init?(focusedWindow: @escaping () -> AXUIElement?) {
        guard let original = focusedWindow() else { return nil }
        self.original = original
        self.focusedWindow = focusedWindow
    }

    var isFocused: Bool {
        guard let current = focusedWindow() else { return false }
        return CFEqual(original, current)
    }
}
