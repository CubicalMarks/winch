import AppKit

@MainActor
package final class AliasEditor: NSVisualEffectView, NSTextFieldDelegate {
    private var edit: AliasEdit
    private let field = NSTextField(frame: CGRect(x: 16, y: 58, width: 328, height: 24))
    private let strip = NSScrollView(frame: CGRect(x: 16, y: 30, width: 328, height: 22))
    private var chips = AliasChips(names: [])
    private let status = NSTextField(wrappingLabelWithString: "")
    private let done: () -> Void

    package init(target: WindowIdentity, title: String, done: @escaping () -> Void) {
        edit = AliasEdit(target: target)
        self.done = done
        super.init(frame: CGRect(x: 0, y: 0, width: 360, height: 124))
        material = .popover
        state = .active
        // Clip the behind-window material as well as the view’s contents.
        maskImage = NSImage(size: bounds.size, flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 16, yRadius: 16).fill()
            return true
        }
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        heading.lineBreakMode = .byTruncatingTail
        heading.frame = CGRect(x: 16, y: 90, width: 328, height: 18)
        field.placeholderString = "Window alias"
        field.setAccessibilityLabel("Window alias")
        field.delegate = self
        field.bezelStyle = .roundedBezel
        strip.drawsBackground = false
        strip.horizontalScrollElasticity = .none
        status.frame = CGRect(x: 16, y: 3, width: 328, height: 29)
        status.font = .systemFont(ofSize: 11)
        for view in [heading, field, strip, status] { addSubview(view) }
        do {
            try Desktop.validateAliasTarget(target)
            refresh(try Desktop.aliases())
        } catch {
            show(error.message)
        }
    }

    required init?(coder: NSCoder) { nil }

    package func present(in panel: NSPanel, over frame: CGRect) {
        var rect = bounds
        rect.origin = CGPoint(x: frame.midX - rect.width / 2, y: frame.midY - rect.height / 2)
        if let area = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) })?.visibleFrame {
            rect.origin.x = max(area.minX, min(rect.minX, area.maxX - rect.width))
            rect.origin.y = max(area.minY, min(rect.minY, area.maxY - rect.height))
        }
        panel.contentView = nil
        panel.setFrame(rect, display: false)
        panel.contentView = self
        panel.makeFirstResponder(field)
    }

    private func refresh(_ aliases: [String: WindowIdentity]) {
        chips = AliasChips(names: aliases.keys.filter { aliases[$0] == edit.target }.sorted())
        let row = NSView()
        var x: CGFloat = 0
        for name in chips.names {
            let chip = AliasChip(name: name, target: self, action: #selector(removeName))
            chip.setFrameOrigin(CGPoint(x: x, y: 0))
            row.addSubview(chip)
            x = chip.frame.maxX + 5
        }
        row.setFrameSize(CGSize(width: max(strip.bounds.width, x - 5), height: strip.bounds.height))
        strip.documentView = row
        hint()
    }

    private func hint() {
        status.frame.size.height = 23
        status.textColor = .secondaryLabelColor
        if chips.selected != nil {
            status.stringValue = "← → to navigate    ⌫ to remove    Esc to deselect"
        } else {
            status.stringValue = "Return to assign    Esc to cancel" + (chips.names.isEmpty ? "" : "    ⌫ to select")
        }
    }

    private func showSelection() {
        for case let chip as AliasChip in strip.documentView?.subviews ?? [] {
            chip.selected = chip.name == chips.selected
            if chip.selected { chip.scrollToVisible(chip.bounds) }
        }
        hint()
    }

    private func show(_ message: String) {
        status.frame.size.height = 29
        status.textColor = .labelColor
        status.stringValue = message
    }

    @objc private func removeName(_ sender: NSButton) {
        guard let name = (sender.superview as? AliasChip)?.name else { return }
        update(removing: name)
        window?.makeFirstResponder(field)
    }

    private func update(removing name: String? = nil) {
        var saved: [String: WindowIdentity] = [:]
        var accepted = false
        do {
            try Desktop.validateAliasTarget(edit.target)
            try Desktop.withAliases { (aliases) throws(WinchError) in
                if let name {
                    try edit.remove(name, in: &aliases)
                } else {
                    accepted = try edit.assign(field.stringValue, in: &aliases)
                }
                saved = aliases
            }
            if accepted {
                done()
            } else if name != nil {
                edit = AliasEdit(target: edit.target)
                refresh(saved)
            } else {
                show("Already assigned to another window. Press Return again to reassign.")
            }
        } catch {
            edit = AliasEdit(target: edit.target)
            show(error.message)
        }
    }

    package func controlTextDidChange(_ notification: Notification) {
        edit = AliasEdit(target: edit.target)
        chips.selected = nil
        showSelection()
    }

    package func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(NSResponder.insertNewline(_:)):
            if NSApp.currentEvent?.isARepeat != true { update() }
        case #selector(NSResponder.deleteBackward(_:)) where textView.string.isEmpty && !chips.names.isEmpty:
            if let name = chips.backspace(repeating: NSApp.currentEvent?.isARepeat == true) {
                update(removing: name)
            } else {
                showSelection()
            }
        case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveRight(_:)):
            guard chips.selected != nil else { return false }
            chips.move(command == #selector(NSResponder.moveLeft(_:)) ? -1 : 1)
            showSelection()
        case #selector(NSResponder.cancelOperation(_:)):
            if NSApp.currentEvent?.isARepeat == true { return true }
            if chips.selected == nil {
                done()
            } else {
                chips.selected = nil
                showSelection()
            }
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)): break
        default: return false
        }
        return true
    }

    package static func prompt() throws(WinchError) {
        guard let desktop = Desktop(), let target = desktop.focusedWindowIdentity,
            let window = desktop.focusedWindow, var frame = window.frame
        else { throw WinchError("No focused window.") }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        guard let primary = NSScreen.screens.first else { throw WinchError("No display.") }
        frame.origin.y = primary.frame.maxY - frame.maxY
        let panel = AliasPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .modalPanel
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        let editor = AliasEditor(target: target, title: window.title ?? "Window alias") { app.stop(nil) }
        editor.present(in: panel, over: frame)
        panel.orderFrontRegardless()
        panel.makeKey()
        guard panel.isKeyWindow else { throw WinchError("Could not focus the alias editor.") }
        app.run()
        panel.orderOut(nil)
    }
}

private final class AliasPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func resignKey() {
        super.resignKey()
        NSApp.stop(nil)
    }
}

struct AliasChips {
    let names: [String]
    var selected: String?

    mutating func backspace(repeating: Bool) -> String? {
        guard !repeating else { return nil }
        if let selected { return selected }
        selected = names.last
        return nil
    }

    mutating func move(_ step: Int) {
        guard let selected, let index = names.firstIndex(of: selected), names.indices.contains(index + step) else { return }
        self.selected = names[index + step]
    }
}

private final class AliasChip: NSView {
    let name: String
    var selected = false {
        didSet { needsDisplay = true }
    }

    init(name: String, target: AnyObject, action: Selector) {
        self.name = name
        let label = NSTextField(labelWithString: name)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.lineBreakMode = .byTruncatingMiddle
        label.sizeToFit()
        let width = min(220, label.frame.width)
        super.init(frame: CGRect(x: 0, y: 0, width: width + 32, height: 22))
        label.frame = CGRect(x: 7, y: 3, width: width, height: 16)
        toolTip = name
        addSubview(label)
        let remove = NSButton(title: "×", target: target, action: action)
        remove.frame = CGRect(x: width + 9, y: 0, width: 21, height: 22)
        remove.isBordered = false
        remove.font = .systemFont(ofSize: 14)
        remove.setAccessibilityLabel("Remove alias \(name)")
        remove.toolTip = "Remove \(name)"
        addSubview(remove)
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        (selected ? NSColor.controlAccentColor.withAlphaComponent(0.22) : NSColor.labelColor.withAlphaComponent(0.09)).setFill()
        shape.fill()
        if selected {
            NSColor.controlAccentColor.setStroke()
            shape.stroke()
        }
    }
}
