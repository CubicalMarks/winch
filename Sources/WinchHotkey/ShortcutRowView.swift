import SwiftUI

struct ShortcutRows: View {
    let groups: [ShortcutGroup]
    let lines: [ShortcutFile.Line]
    let highlightID: UUID?
    let editor: ShortcutEditor

    var body: some View {
        // Keep the controls alive through filtering. Recreating them when search clears stalls the main thread.
        let visible = Set(lines.map(\.id))
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(groups) { group in
                        let matches = group.lines.filter { visible.contains($0.id) }
                        if !matches.isEmpty {
                            HStack(spacing: 7) {
                                Text(group.id).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                                Text("\(matches.count)").monospacedDigit().foregroundStyle(.tertiary)
                                Rectangle().fill(.separator).frame(height: 1)
                            }.font(.caption).foregroundStyle(.secondary)
                                .padding(.horizontal, 12).padding(.top, 8).frame(height: 30)
                        }
                        ForEach(group.lines) { line in
                            let show = visible.contains(line.id)
                            ShortcutRow(line: line, editor: editor, selected: line.id == highlightID).equatable()
                                .overlay(alignment: .bottom) {
                                    Divider().padding(.horizontal, 12).opacity(line.id == matches.last?.id ? 0 : 1)
                                }
                                .frame(height: show ? 44 : 0).opacity(show ? 1 : 0).accessibilityHidden(!show)
                        }
                    }
                }.padding(.horizontal, 10)
            }.onChange(of: highlightID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }
}

private struct ShortcutRow: View, @MainActor Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.selected == rhs.selected && lhs.line.id == rhs.line.id && lhs.line.text.utf8.elementsEqual(rhs.line.text.utf8)
            && lhs.editor === rhs.editor
    }
    let line: ShortcutFile.Line
    let editor: ShortcutEditor
    let selected: Bool
    @Environment(\.isEnabled) var enabled
    @State private var hovered = false

    var body: some View {
        let action = line.action
        let details = action.details
        let showActions = enabled && (selected || hovered)
        let background = selected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(showActions ? 0.065 : 0)
        HStack(spacing: 2) {
            Button {
                editor.selection.id = line.id
            } label: {
                HStack(spacing: 10) {
                    Group {
                        if let key = line.key {
                            Keycaps(key: key, scale: key.rowScale)
                        } else {
                            Text("Invalid").foregroundStyle(.red)
                        }
                    }.frame(width: 140, alignment: .leading).layoutPriority(1)
                    Image(systemName: action.kind.symbol).font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.accentColor).frame(width: 28, height: 28).layoutPriority(1)
                        .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    if action.kind == .shell {
                        Text(line.command.isEmpty ? line.text : line.command).font(.system(.body, design: .monospaced))
                    } else {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(action.title).fontWeight(.medium)
                            if !details.isEmpty { Text(details).font(.callout).foregroundStyle(.secondary) }
                        }
                    }
                    Spacer(minLength: 0)
                }.lineLimit(1).frame(height: 44).contentShape(Rectangle())
            }
            .simultaneousGesture(TapGesture(count: 2).onEnded { editor.edit(line) })
            .accessibilityAction { editor.edit(line) }
            .help(line.text).accessibilityLabel(line.shortcut + ", " + action.summary)
            .opacity(line.disabled ? 0.55 : 1).padding(.trailing, 10)
            HStack(spacing: 2) {
                Button {
                    editor.duplicate(line)
                } label: {
                    Image(systemName: "plus.square.on.square").frame(width: 30, height: 30).contentShape(Rectangle())
                }.help("Duplicate (⌘D)").accessibilityLabel("Duplicate")
                Button {
                    editor.remove(line)
                } label: {
                    Image(systemName: "trash").frame(width: 30, height: 30).contentShape(Rectangle())
                }.help("Remove (⌘⌫)").accessibilityLabel("Remove")
            }.foregroundStyle(.secondary)
                .opacity(showActions ? 1 : 0).accessibilityHidden(!showActions)
            Toggle("Enable " + line.shortcut, isOn: Binding(get: { !line.disabled }, set: { _ in editor.toggle(line) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.mini).opacity(0.65).frame(width: 44)
                .disabled(line.key == nil || line.command.isEmpty).padding(.leading, 4)
        }.buttonStyle(.plain).padding(.horizontal, 12)
            .background(background, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle()).onHover { hovered = $0 }
    }
}

// Fit long chords, including Space and hex key codes, in the same column.
extension Hotkey {
    fileprivate var rowScale: CGFloat {
        let modifiers = CGFloat(Self.modifierNames(modifiers).count)
        let keyWidth = max(54, CGFloat(Self.keycap(keyName).count) * 17 + 16)
        return min(0.48, 140 / (62 * modifiers + keyWidth))
    }
}
