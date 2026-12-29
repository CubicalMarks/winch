import AppKit
import Carbon
import CryptoKit
import SwiftUI

struct ShortcutGroup: Identifiable {
    let id: String
    var lines: [ShortcutFile.Line] = []

    static func title(for kind: ShortcutAction.Kind) -> String {
        switch kind {
        case .focus, .focusAlias: "Focus"
        case .move, .swap, .snap: kind.title
        case .grow, .shrink: "Resize"
        case .desktop: "Desktops"
        case .switcher: "Switch Windows"
        case .hide, .unhide, .quit: "Applications"
        case .shell: "Shell Commands"
        case .alias, .summon, .undo, .zen, .close, .minimize, .restore, .raise, .fullscreen: "Windows"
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
    var reloadAvailable = false
    private var pendingReload: String?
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

    @objc func findShortcut() {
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

    @objc func addShortcut() {
        guard draft == nil else { return }
        draft = ShortcutDraft()
    }

    nonisolated static func canReload(_ file: URL) -> Bool {
        guard let path = try? HotkeyAgent.configPath() else { return false }
        return ShortcutFile.resolvedTarget(URL(fileURLWithPath: path)) == ShortcutFile.resolvedTarget(file)
            && FileManager.default.fileExists(atPath: HotkeyAgent.file.path)
    }

    init(_ file: URL) throws {
        document = try ShortcutFile(file)
        super.init()
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(reloadFinished), name: HotkeyAgent.reply, object: nil,
            suspensionBehavior: .deliverImmediately)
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

    private func bringForward() {
        guard let window = NSApp.modalWindow ?? window else { return }
        if NSApp.isHidden { NSApp.unhide(nil) }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    nonisolated static func portName(for file: URL) -> String {
        let path = ShortcutFile.resolvedTarget(file).path
        let digest = SHA256.hash(data: Data(path.utf8))
        return "io.github.cubicalmarks.winch.editor.\(getuid()).\(Data(digest).base64EncodedString())"
    }

    // One named port per config. The port disappears with the process, even after a crash.
    private static func claimEditor(for file: URL) throws -> CFMessagePort? {
        let name = portName(for: file) as CFString
        if let port = CFMessagePortCreateLocal(
            nil, name,
            { _, _, _, _ in
                MainActor.assumeIsolated { (NSApp.delegate as? ShortcutEditor)?.bringForward() }
                return nil
            }, nil, nil)
        {
            return port
        }
        guard let existing = CFMessagePortCreateRemote(nil, name),
            CFMessagePortSendRequest(existing, 0, nil, 1, 0, nil, nil) == kCFMessagePortSuccess
        else { throw HotkeyError("Could not contact the shortcut editor for \(file.path). Try again.") }
        return nil
    }

    static func run(_ file: URL) throws {
        guard let port = try claimEditor(for: file) else { return }
        defer { CFMessagePortInvalidate(port) }
        ProcessInfo.processInfo.processName = "Winch Shortcuts"
        let app = NSApplication.shared
        let editor = try ShortcutEditor(file)
        app.delegate = editor
        app.setActivationPolicy(.regular)
        editor.installMenus()
        app.finishLaunching()
        app.applicationIconImage = NSImage(data: Data(PackageResources.mark_png))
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
        window.collectionBehavior.insert(.moveToActiveSpace)
        CFMessagePortSetDispatchQueue(port, .main)
        DispatchQueue.main.async { editor.bringForward() }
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
        case .alertFirstButtonReturn: return save() != nil
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    func windowWillClose(_ notification: Notification) { NSApp.stop(nil) }

    // Shell validation pumps the main run loop. SwiftUI can read the document
    // during validation, so publish only the completed mutation.
    private func updateDocument<T>(_ change: (inout ShortcutFile) throws -> T) rethrows -> T {
        var updated = document
        let result = try change(&updated)
        document = updated
        return result
    }

    @objc func saveAndReload() {
        guard draft == nil, reloadAvailable, let config = save() else { return }
        do {
            guard Self.canReload(config.file) else { throw HotkeyError("The login agent no longer uses this file.") }
            try HotkeyAgent.reload(validated: config, onRequest: awaitReload)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func awaitReload(_ request: String?) {
        pendingReload = request
        guard let request else {
            message = "Restart requested"
            return
        }
        message = "Reloading…"
        Task { [weak self] in
            try await Task.sleep(for: .seconds(5))
            guard let self, pendingReload == request else { return }
            pendingReload = nil
            message = "Reload unconfirmed"
        }
    }

    @objc func reloadFinished(_ notification: Notification) {
        guard let request = notification.object as? String, request == pendingReload,
            let applied = notification.userInfo?["applied"] as? Bool
        else { return }
        pendingReload = nil
        message = applied ? "Shortcuts reloaded" : "Reload failed"
    }

    @discardableResult
    func save() -> HotkeyConfiguration? {
        do {
            let config = try updateDocument { try $0.save() }
            pendingReload = nil
            message = "Saved"
            return config
        } catch {
            NSAlert(error: error).runModal()
            return nil
        }
    }
}

private struct ShortcutList: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let editor: ShortcutEditor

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
                Button("Save") { editor.save() }
                    .disabled(!changed)
                if editor.reloadAvailable {
                    Button("Save & Reload") { editor.saveAndReload() }.buttonStyle(.borderedProminent)
                }
            }.padding(.horizontal, 16).padding(.vertical, 10)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 600, minHeight: 360)
        .disabled(editor.draft != nil)
        .accessibilityHidden(editor.draft != nil)
        .overlay {
            ZStack {
                if let draft = editor.draft {
                    Color.black.opacity(scheme == .light ? 0.14 : 0.24).ignoresSafeArea().onTapGesture {}
                        .transition(.opacity)
                    ShortcutForm(draft: draft, editor: editor).id(draft.id)
                        .zIndex(1)
                        .transition(
                            .asymmetric(
                                insertion: .opacity.combined(with: .offset(y: 8)),
                                removal: .opacity.combined(with: .offset(y: 4))
                            ))
                }
            }
            .animation(
                reduceMotion ? nil : (editor.draft == nil ? .easeIn(duration: 0.10) : .easeOut(duration: 0.14)),
                value: editor.draft != nil)
        }
        .task {
            let file = editor.document.file
            editor.reloadAvailable = await Task.detached {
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
