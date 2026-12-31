import AppKit
import SwiftUI
import WinchAliases

struct ShortcutDraft: Identifiable {
    let id = UUID()
    var original: UUID?
    var shortcut = ""
    var action = ShortcutAction()
    var disabled = false
    var alternate: ShortcutAction?

    // Keep both sets of edits when switching command types.
    var shellMode: Bool {
        get { action.kind == .shell }
        set {
            guard newValue != shellMode else { return }
            let previous = action
            if let alternate {
                action = alternate
            } else if newValue {
                action = ShortcutAction(.shell)
                if original != nil || previous.command != ShortcutAction().command { action.shell = previous.command }
            } else {
                action = ShortcutAction()
            }
            alternate = previous
        }
    }
}

private struct InlineShortcutField: View {
    @Binding var shortcut: String
    let startAutomatically: Bool
    weak var window: NSWindow?
    @StateObject private var recorder = ShortcutRecorder()
    @State private var autoStart = ShortcutAutoStart()
    @State private var problem: String?
    @State private var hovered = false

    var body: some View {
        VStack(spacing: 8) {
            Group {
                if let keys = recorder.capture?.keys {
                    if keys.key == nil && keys.held.isEmpty {
                        Label("Press a shortcut", systemImage: "record.circle").font(.title3.weight(.medium)).foregroundStyle(
                            Color.accentColor)
                    } else {
                        Keycaps(key: keys.key, held: keys.held, pressed: keys.pressed)
                    }
                } else {
                    Button(action: record) {
                        if let key = Hotkey(description: shortcut) {
                            Keycaps(key: key).accessibilityElement(children: .ignore).accessibilityLabel(key.binding)
                        } else {
                            Label("Click to set shortcut", systemImage: "keyboard").font(.title3).foregroundStyle(Color.accentColor)
                        }
                    }.buttonStyle(.plain).help("Record shortcut")
                        .onHover { hovered = $0 }
                        .contextMenu { Button("Paste Shortcut", action: paste) }
                }
            }.frame(height: 58)
            if let problem {
                Text(problem).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Paste Shortcut", action: paste)
            } else if recorder.capture != nil {
                Text("Esc to cancel").foregroundStyle(.secondary)
            } else {
                Text(shortcut.isEmpty ? " " : "Click the keys to change").foregroundStyle(hovered ? Color.accentColor : .secondary)
            }
        }
        .font(.callout).frame(maxWidth: .infinity)
        .task { startIfReady() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in startIfReady() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in startIfReady() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { notification in
            if notification.object as? NSWindow === window { recorder.stop() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in recorder.stop() }
        .onDisappear { recorder.stop() }
        .task(id: recorder.capture != nil) {
            if recorder.capture != nil { await recorder.checkAccess() }
        }
    }

    private func startIfReady() {
        if autoStart.take(isNew: startAutomatically, active: NSApp.isActive, windowFocused: window?.isKeyWindow == true) {
            record()
        }
    }

    private func record() {
        problem = nil
        do { try recorder.start { shortcut = $0.binding } } catch { problem = error.localizedDescription }
    }

    private func paste() {
        guard let value = NSPasteboard.general.string(forType: .string),
            let key = Hotkey(description: value.trimmingCharacters(in: .whitespacesAndNewlines))
        else {
            problem = "Copy a shortcut such as ctrl + alt - 1 first."
            return
        }
        shortcut = key.binding
        problem = nil
    }
}

struct ShortcutForm: View {
    @State var draft: ShortcutDraft
    let editor: ShortcutEditor
    @Environment(\.colorScheme) private var scheme
    @State private var formHeight: CGFloat?
    @State private var error: String?

    private var issue: String? {
        guard let key = Hotkey(description: draft.shortcut), !draft.shortcut.contains(where: \.isNewline) else {
            return draft.shortcut.isEmpty ? "" : "Enter a valid shortcut."
        }
        if !draft.disabled, let index = editor.document.conflict(for: key, excluding: draft.original) {
            let existing = editor.document.lines[index].action
            return "Already assigned on line \(index + 1) · \(existing.summary)"
        }
        if !draft.action.valid {
            if draft.action.kind == .focusAlias {
                return draft.action.aliasName.isEmpty ? "" : AliasName.guidance
            }
            return draft.action.kind == .shell
                ? "Enter a single command line." : "Use whole points. Step must be positive and gap at least zero."
        }
        return nil
    }

    var body: some View {
        ScrollView {
            content
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: {
                    formHeight = $0
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 480)
        .frame(maxHeight: formHeight)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .background {
            RoundedRectangle(cornerRadius: 20)
                .fill(scheme == .light ? Color.white : Color(nsColor: .windowBackgroundColor))
                .shadow(color: .black.opacity(0.22), radius: 24, y: 8)
        }
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.primary.opacity(0.1)) }
        .padding(16)
    }

    private var content: some View {
        let issue = issue
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(draft.original == nil ? "New shortcut" : "Edit shortcut", systemImage: "keyboard")
                    .font(.headline)
                Spacer()
                if draft.disabled { Text("Disabled").foregroundStyle(.secondary) }
            }
            InlineShortcutField(shortcut: $draft.shortcut, startAutomatically: draft.original == nil, window: editor.window)
            Picker("Command type", selection: $draft.shellMode) {
                Label("Winch action", systemImage: "macwindow").tag(false)
                Label("Shell command", systemImage: "terminal").tag(true)
            }.labelsHidden().pickerStyle(.segmented).controlSize(.large).frame(maxWidth: .infinity)

            if draft.shellMode {
                TextField("Enter a shell command", text: $draft.action.shell, axis: .vertical)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(4...7).font(.system(.body, design: .monospaced)).textFieldStyle(.plain)
                    .padding(12).background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
            } else {
                VStack(spacing: 0) {
                    setting("Action") { ShortcutMenu(action: $draft.action) }
                    options
                }.padding(.horizontal, 16).padding(.vertical, 8)
                    .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
                HStack(alignment: .top) {
                    Image(systemName: "terminal")
                    Text(draft.action.command).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }.foregroundStyle(.secondary)
            }
            if let warning = issue ?? error, !warning.isEmpty {
                Text(warning).foregroundStyle(.red).lineLimit(3).fixedSize(horizontal: false, vertical: true).help(warning)
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { editor.draft = nil }.keyboardShortcut(.cancelAction)
                Button(draft.original == nil ? "Add" : "Done") { commit() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(issue != nil)
            }
        }.padding(18).frame(width: 480).fixedSize(horizontal: false, vertical: true)
    }

    private func setting<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(label)
            Spacer()
            content().labelsHidden().fixedSize()
        }.frame(minHeight: 30)
    }

    @ViewBuilder private var options: some View {
        let action = draft.action
        if [.focus, .move, .swap].contains(action.kind) {
            DirectionPicker(kind: action.kind, choice: $draft.action.choice)
        } else if action.kind == .focusAlias {
            setting("Alias") {
                TextField("editor", text: $draft.action.aliasName).frame(width: 200).accessibilityLabel("Window alias")
            }
        } else if action.kind == .snap {
            SnapPicker(selection: $draft.action.choice)
        } else if !action.kind.choices.isEmpty {
            setting(action.resize ? "Axis" : "Target") {
                Picker("Target", selection: $draft.action.choice) {
                    ForEach(action.kind.choices, id: \.self) { Text(friendly($0)).tag($0) }
                }
            }
        }
        if action.resize {
            setting("Anchor") {
                Picker("Anchor", selection: $draft.action.anchor) {
                    Text("Automatic").tag("")
                    ForEach(ShortcutAction.anchors, id: \.self) { Text(friendly($0)).tag($0) }
                }
            }
        }
        if action.usesStep || action.kind == .snap {
            let value = action.usesStep ? $draft.action.step : $draft.action.gap
            let label = action.usesStep ? "Step" : "Gap"
            setting(label) {
                HStack(spacing: 6) {
                    TextField(action.usesStep ? "10" : "0", text: value)
                        .multilineTextAlignment(.trailing).frame(width: 56).monospacedDigit().accessibilityLabel(label)
                    Text("pt").foregroundStyle(.secondary)
                }
            }
        }
        if action.kind == .switcher {
            setting("Spaces") {
                Picker("Spaces", selection: $draft.action.scope) {
                    Text("Active Spaces").tag("current")
                    Text("All Spaces").tag("all")
                    Text("Current screen").tag("screen")
                }
            }
            setting("Hold") {
                Picker("Hold", selection: $draft.action.hold) {
                    Text("None").tag("")
                    Text("Command").tag("cmd")
                    Text("Option").tag("option")
                }
            }
            Divider().padding(.vertical, 4)
            option("Reverse direction", $draft.action.reverse)
        }
        if action.usesVisibleOnly {
            Toggle("Visible desktops only", isOn: $draft.action.visibleOnly)
                .toggleStyle(.checkbox).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
        }
        if action.usesSmooth {
            Divider().padding(.vertical, 4)
            if action.usesCycle {
                HStack {
                    if action.usesSmart {
                        Toggle("Smart fit", isOn: $draft.action.smart).help("Fit remaining space")
                        Spacer()
                    }
                    Toggle("Cycle sizes", isOn: $draft.action.cycle)
                    Spacer()
                    Toggle("Smooth animation", isOn: $draft.action.smooth)
                }.toggleStyle(.checkbox).frame(minHeight: 30)
            } else {
                option("Smooth animation", $draft.action.smooth)
            }
        }
    }

    private func option(_ title: String, _ value: Binding<Bool>) -> some View {
        setting(title) { Toggle(title, isOn: value).toggleStyle(.switch).controlSize(.small) }
    }

    private func commit() {
        let command = draft.action.command
        let text = draft.shortcut + " : " + command
        do {
            _ = try HotkeyConfiguration(file: editor.document.file, source: text)
            if let index = editor.document.lines.firstIndex(where: { $0.id == draft.original }) {
                let old = editor.document.lines[index]
                if old.shortcut != draft.shortcut || old.command != command {
                    editor.document.lines[index].text = (draft.disabled ? "# " : "") + text
                }
            } else {
                editor.document.append(text)
            }
            editor.draft = nil
        } catch { self.error = error.localizedDescription }
    }
}
