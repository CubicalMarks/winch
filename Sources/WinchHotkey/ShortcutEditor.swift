import AppKit
import Carbon
import SwiftUI

struct ShortcutGroup: Identifiable {
    let id: String
    var lines: [ShortcutFile.Line] = []

    static func title(for kind: ShortcutAction.Kind) -> String {
        switch kind {
        case .focus, .move, .snap: kind.title
        case .grow, .shrink: "Resize"
        case .desktop: "Desktops"
        case .switcher: "Switch Windows"
        case .hide, .unhide, .quit: "Applications"
        case .shell: "Shell Commands"
        case .summon, .undo, .zen, .close, .minimize, .restore, .raise, .fullscreen: "Windows"
        }
    }
}

struct ShortcutSelection {
    var id: UUID?

    mutating func removing(_ removed: UUID, from lines: [ShortcutFile.Line]) {
        guard let index = lines.firstIndex(where: { $0.id == removed }) else { return }
        if index + 1 < lines.count {
            id = lines[index + 1].id
        } else {
            id = index > 0 ? lines[index - 1].id : nil
        }
    }

    mutating func move(up: Bool, in lines: [ShortcutFile.Line]) {
        guard let index = lines.firstIndex(where: { $0.id == id }) else {
            id = up ? lines.last?.id : lines.first?.id
            return
        }
        id = lines[up ? max(0, index - 1) : min(lines.count - 1, index + 1)].id
    }
}

private final class ShortcutWindow: NSWindow {
    override func sendEvent(_ event: NSEvent) {
        guard event.type == .keyDown, let editor = delegate as? ShortcutEditor, editor.draft == nil,
            !(firstResponder is NSText), !(firstResponder is NSControl)
        else { return super.sendEvent(event) }

        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key = Int(event.keyCode)
        if modifiers.isEmpty, key == kVK_DownArrow || key == kVK_UpArrow {
            editor.moveSelection(up: key == kVK_UpArrow)
            return
        }
        if modifiers == .command, key == kVK_Delete || event.charactersIgnoringModifiers == "d" {
            if !event.isARepeat, let line = editor.selectedLine {
                if key == kVK_Delete { editor.remove(line) } else { editor.duplicate(line) }
            }
            return
        }
        if modifiers.isEmpty, [kVK_Return, kVK_ANSI_KeypadEnter, kVK_Space].contains(key), let line = editor.selectedLine {
            if !event.isARepeat {
                if key == kVK_Space { editor.toggle(line) } else { editor.edit(line) }
            }
            return
        }
        super.sendEvent(event)
    }
}

@MainActor @Observable
final class ShortcutEditor: NSObject, NSApplicationDelegate, NSWindowDelegate, NSToolbarDelegate, NSSearchFieldDelegate {
    var document: ShortcutFile
    var message = ""
    var query = "" {
        didSet { if query != oldValue { selection.id = nil } }
    }
    var selection = ShortcutSelection()
    var highlightID: UUID? { draft == nil ? selection.id : draft?.original }
    // Order groups by their first shortcut. The document stays in file order.
    var groups: [ShortcutGroup] {
        var groups: [ShortcutGroup] = []
        for line in document.lines where line.visible {
            let title = ShortcutGroup.title(for: line.action.kind)
            if let index = groups.firstIndex(where: { $0.id == title }) {
                groups[index].lines.append(line)
            } else {
                groups.append(ShortcutGroup(id: title, lines: [line]))
            }
        }
        return groups
    }

    func filtered(_ groups: [ShortcutGroup]) -> [ShortcutFile.Line] {
        let lines = groups.flatMap(\.lines)
        let query = query
        return query.isEmpty ? lines : lines.filter { $0.text.localizedCaseInsensitiveContains(query) }
    }

    var results: [ShortcutFile.Line] { filtered(groups) }

    var selectedLine: ShortcutFile.Line? {
        guard let id = selection.id else { return nil }
        return results.first { $0.id == id }
    }

    func moveSelection(up: Bool) {
        selection.move(up: up, in: results)
    }

    func toggle(_ line: ShortcutFile.Line) {
        guard let key = line.key, !line.command.isEmpty else { return }
        selection.id = line.id
        let enabled = line.disabled
        var replace: UUID?
        if enabled, let index = document.conflict(for: key, excluding: line.id) {
            let other = document.lines[index]
            let alert = NSAlert()
            alert.messageText = "Switch the action for \(key.display)?"
            alert.informativeText =
                "Disable line \(index + 1) and enable this shortcut instead?\n\nCurrent: \(other.command)\nNew: \(line.command)"
            alert.addButton(withTitle: "Switch Action")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            replace = other.id
        }
        do { try updateDocument { try $0.setEnabled(enabled, id: line.id, replacing: replace) } } catch {
            NSAlert(error: error).runModal()
        }
    }

    func edit(_ line: ShortcutFile.Line) {
        selection.id = line.id
        draft = ShortcutDraft(original: line.id, shortcut: line.shortcut, action: line.action, disabled: line.disabled)
    }

    func duplicate(_ line: ShortcutFile.Line) {
        selection.id = line.id
        draft = ShortcutDraft(action: line.action)
    }

    func remove(_ line: ShortcutFile.Line) {
        selection.removing(line.id, from: results)
        document.lines.removeAll { $0.id == line.id }
    }

    @objc private func findShortcut() {
        guard draft == nil else { return }
        search.beginSearchInteraction()
        search.searchField.selectText(nil)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard draft == nil, !textView.hasMarkedText() else { return false }
        let up = command == #selector(NSResponder.moveUp(_:))
        guard up || command == #selector(NSResponder.moveDown(_:)) || command == #selector(NSResponder.insertNewline(_:)) else {
            return false
        }
        window?.makeFirstResponder(nil)
        if command == #selector(NSResponder.insertNewline(_:)) {
            if let line = selectedLine ?? results.first { edit(line) }
        } else {
            moveSelection(up: up)
        }
        return true
    }

    var draft: ShortcutDraft? {
        didSet {
            if draft != nil { window?.makeFirstResponder(nil) }
            search.searchField.isEnabled = draft == nil
            add.isEnabled = draft == nil
        }
    }
    weak var window: NSWindow?
    private let search = NSSearchToolbarItem(itemIdentifier: .init("search"))
    private let add = NSToolbarItem(itemIdentifier: .init("add"))

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, search.itemIdentifier, add.itemIdentifier]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        [search, add].first { $0.itemIdentifier == id }
    }

    func controlTextDidChange(_ notification: Notification) {
        if let field = notification.object as? NSSearchField { query = field.stringValue }
    }

    @objc private func addShortcut() {
        guard draft == nil else { return }
        draft = ShortcutDraft()
    }

    nonisolated static func canReload(_ file: URL) -> Bool {
        guard let path = try? HotkeyAgent.configPath() else { return false }
        return URL(fileURLWithPath: path).resolvingSymlinksInPath() == file.resolvingSymlinksInPath()
            && FileManager.default.fileExists(atPath: HotkeyAgent.file.path)
    }

    init(_ file: URL) throws {
        document = try ShortcutFile(file)
        super.init()
        search.searchField.delegate = self
        search.searchField.placeholderString = "Search shortcuts"
        search.preferredWidthForSearchField = 216
        add.autovalidates = false
        add.label = "Add Shortcut"
        add.toolTip = "Add Shortcut (⌘N)"
        add.image = NSImage(systemSymbolName: "plus", accessibilityDescription: add.label)
        add.target = self
        add.action = #selector(addShortcut)
    }

    static func run(_ file: URL) throws {
        let app = NSApplication.shared
        let editor = try ShortcutEditor(file)
        app.delegate = editor
        app.setActivationPolicy(.regular)
        let menu = NSMenu()
        let application = NSMenu()
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = application
        application.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        application.addItem(withTitle: "Quit Winch Shortcuts", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let fileMenu = NSMenu(title: "File")
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = fileMenu
        fileMenu.addItem(withTitle: "Add Shortcut", action: #selector(addShortcut), keyEquivalent: "n").target = editor
        let edit = NSMenu(title: "Edit")
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = edit
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Find Shortcut…", action: #selector(findShortcut), keyEquivalent: "f").target = editor
        app.mainMenu = menu
        app.finishLaunching()
        app.activate()
        let window = ShortcutWindow(
            contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        editor.window = window
        window.title = "Shortcuts"
        let toolbar = NSToolbar(identifier: "WinchShortcuts")
        toolbar.delegate = editor
        toolbar.displayMode = .iconOnly
        window.toolbarStyle = .unified
        window.toolbar = toolbar
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = true
        window.delegate = editor
        window.isReleasedWhenClosed = false
        let availableHeight = window.screen?.visibleFrame.height ?? 820
        let height = min(820, max(360, availableHeight - 32))
        window.setFrame(NSRect(origin: .zero, size: NSSize(width: 840, height: height)), display: false)
        window.contentMinSize = NSSize(width: 600, height: 360)
        let host = NSHostingView(rootView: ShortcutList(editor: editor))
        host.sizingOptions = []
        window.contentView = host
        window.center()
        window.makeKeyAndOrderFront(nil)
        withExtendedLifetime(window) { app.run() }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if draft != nil {
            draft = nil
            return false
        }
        return confirmClose()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // A draft is not part of the document until the user chooses Add or Done.
        guard draft == nil, sender.modalWindow == nil else { return .terminateCancel }
        return confirmClose() ? .terminateNow : .terminateCancel
    }

    private func confirmClose() -> Bool {
        guard document.changed else { return true }
        let alert = NSAlert()
        alert.messageText = "Save changes to \(document.file.lastPathComponent)?"
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard Changes")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save(reload: false)
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    func windowWillClose(_ notification: Notification) { NSApp.stop(nil) }

    // Shell validation pumps the main run loop. SwiftUI can read the document
    // during validation, so publish only the completed mutation.
    private func updateDocument(_ change: (inout ShortcutFile) throws -> Void) rethrows {
        var updated = document
        try change(&updated)
        document = updated
    }

    @discardableResult
    func save(reload: Bool) -> Bool {
        do {
            try updateDocument { try $0.save() }
            message = "Saved"
            if reload {
                guard Self.canReload(document.file) else { throw HotkeyError("Saved, but the login agent uses a different file.") }
                try HotkeyAgent.reload()
                message = "Reload requested"
            }
            return true
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
    }
}

private struct ShortcutList: View {
    let editor: ShortcutEditor
    @State private var reloadAvailable = false

    var body: some View {
        let groups = editor.groups
        let lines = editor.filtered(groups)
        let changed = editor.document.changed
        VStack(spacing: 0) {
            ShortcutRows(groups: groups, lines: lines, highlightID: editor.highlightID, editor: editor)
                .overlay {
                    if lines.isEmpty {
                        ContentUnavailableView(editor.query.isEmpty ? "No shortcuts" : "No results", systemImage: "keyboard")
                    }
                }
            Divider()
            ShortcutHints().padding(.horizontal, 16).padding(.top, 9)
            HStack(spacing: 12) {
                Text("\(editor.document.lines.filter { $0.visible && !$0.disabled }.count) enabled").fontWeight(.medium)
                Text((editor.document.file.path as NSString).abbreviatingWithTildeInPath)
                    .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(editor.document.file.path)
                Text(changed ? "Unsaved changes" : editor.message).foregroundStyle(.secondary)
                Spacer()
                Button("Save") { editor.save(reload: false) }
                    .keyboardShortcut("s").disabled(!changed)
                if reloadAvailable {
                    Button("Save & Reload") { editor.save(reload: true) }.buttonStyle(.borderedProminent)
                }
            }.padding(.horizontal, 16).padding(.vertical, 10)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 600, minHeight: 360)
        .disabled(editor.draft != nil)
        .accessibilityHidden(editor.draft != nil)
        .overlay {
            if let draft = editor.draft {
                ShortcutForm(draft: draft, editor: editor).id(draft.id)
            }
        }
        .task {
            let file = editor.document.file
            reloadAvailable = await Task.detached {
                ShortcutEditor.canReload(file) && ((try? HotkeyAgent.status()) ?? .unloaded) != .unloaded
            }.value
        }
    }
}

private struct ShortcutHints: View {
    private static let hints = [
        ("↑↓", "Select"), ("↩", "Edit"), ("Space", "Toggle"), ("⌘F", "Search"),
        ("⌘N", "Add"), ("⌘D", "Duplicate"), ("⌘⌫", "Remove"),
    ]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Self.hints, id: \.0) { keys, action in
                if keys != Self.hints.first?.0 { Spacer(minLength: 4) }
                HStack(spacing: 4) {
                    Text(keys).fontWeight(.semibold)
                        .padding(.horizontal, 5).frame(height: 18)
                        .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
                    Text(action).foregroundStyle(.secondary)
                }.fixedSize()
            }
        }.font(.caption)
    }
}
