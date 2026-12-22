import SwiftUI

struct DirectionPicker: View {
    let kind: ShortcutAction.Kind
    @Binding var choice: String

    private var destination: Binding<MoveDestination> {
        Binding(get: { MoveDestination(choice: choice) }, set: { choice = $0.switching(from: choice) })
    }

    var body: some View {
        let options = kind == .focus ? kind.choices : destination.wrappedValue.choices
        if kind == .move {
            Picker("Move", selection: destination) {
                ForEach(MoveDestination.allCases, id: \.self) { mode in
                    Text(mode.rawValue.capitalized).tag(mode)
                }
            }.labelsHidden().pickerStyle(.segmented).padding(.vertical, 6)
        }
        HStack(spacing: 6) {
            Text("Direction")
            Spacer()
            ForEach(options, id: \.self) { value in
                let selected = choice == value
                let direction = String(value.split(separator: " ").last ?? "")
                let label = direction == "prev" ? "Previous" : direction.capitalized
                let symbol =
                    switch direction {
                    case "last": "arrow.uturn.backward"
                    case "center": "scope"
                    case "prev": "arrow.left"
                    case "next": "arrow.right"
                    default: "arrow." + direction
                    }
                Button {
                    choice = value
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: symbol).fontWeight(.semibold)
                        if !ShortcutAction.directions.contains(direction) { Text(label) }
                    }
                    .padding(.horizontal, 8)
                    .frame(minWidth: 36, minHeight: 28)
                    .foregroundStyle(selected ? Color.white : .primary)
                    .background(selected ? Color.accentColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(label)
                .accessibilityLabel(label)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.padding(.vertical, 5)
    }
}
