import AppKit

@MainActor
package final class WinchPanel: NSPanel {
    package convenience init(frame: CGRect = .zero, label: String, delegate: NSWindowDelegate) {
        self.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        animationBehavior = .none
        hidesOnDeactivate = false
        level = .modalPanel
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        setAccessibilityLabel(label)
        self.delegate = delegate
    }

    package override var canBecomeKey: Bool { childWindows?.isEmpty != false }
}
