import SwiftUI

struct ShortcutMenu: View {
    @Binding var action: ShortcutAction

    var body: some View {
        Menu {
            group("Navigate", [.focus, .focusAlias, .switcher, .desktop])
            group("Arrange", [.move, .swap, .snap, .grow, .shrink, .summon, .zen, .undo])
            group("Window", [.alias, .close, .minimize, .restore, .raise, .fullscreen])
            group("Application", [.hide, .unhide, .quit])
        } label: {
            Label(action.kind.title, systemImage: action.kind.symbol)
        }.accessibilityLabel("Action, " + action.kind.title)
    }

    private func group(_ title: String, _ kinds: [ShortcutAction.Kind]) -> some View {
        Section(title) {
            ForEach(kinds, id: \.self) { kind in
                Toggle(
                    isOn: Binding(
                        get: { action.kind == kind },
                        set: { selected in
                            guard selected else { return }
                            var next = ShortcutAction(kind)
                            next.directory = action.directory
                            action = next
                        })
                ) { Label(kind.title, systemImage: kind.symbol) }
            }
        }
    }
}
