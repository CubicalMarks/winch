import SwiftUI

enum SnapPreview: String, CaseIterable {
    case left, center, right, up, down, topLeft, topRight, bottomLeft, bottomRight, fill

    // A representative first snap. Vertical snaps retain the window's column.
    static let screen = CGRect(x: 0, y: 0, width: 32, height: 20)
    static let column = CGRect(x: 6, y: 0, width: 20, height: 20)

    var frame: CGRect {
        switch self {
        case .left: CGRect(x: 0, y: 0, width: 16, height: 20)
        case .center: CGRect(x: 8, y: 0, width: 16, height: 20)
        case .right: CGRect(x: 16, y: 0, width: 16, height: 20)
        case .up: CGRect(x: Self.column.minX, y: 0, width: Self.column.width, height: 10)
        case .down: CGRect(x: Self.column.minX, y: 10, width: Self.column.width, height: 10)
        case .topLeft: CGRect(x: 0, y: 0, width: 16, height: 10)
        case .topRight: CGRect(x: 16, y: 0, width: 16, height: 10)
        case .bottomLeft: CGRect(x: 0, y: 10, width: 16, height: 10)
        case .bottomRight: CGRect(x: 16, y: 10, width: 16, height: 10)
        case .fill: Self.screen
        }
    }

    var name: String {
        switch self {
        case .up: "Top"
        case .down: "Bottom"
        case .topLeft: "Top left"
        case .topRight: "Top right"
        case .bottomLeft: "Bottom left"
        case .bottomRight: "Bottom right"
        default: rawValue.capitalized
        }
    }

    var hint: String {
        self == .up || self == .down ? name + " · Keep current width" : name
    }
}

struct SnapPicker: View {
    @Binding var selection: String
    @State private var hovered: SnapPreview?

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Position")
                Spacer()
                Text((hovered ?? SnapPreview(rawValue: selection))?.hint ?? "").foregroundStyle(.secondary)
            }
            HStack(spacing: 0) {
                ForEach(SnapPreview.allCases, id: \.self) { position in
                    let selected = position.rawValue == selection
                    let emphasized = selected || hovered == position
                    let frame = position.frame
                    Button {
                        selection = position.rawValue
                    } label: {
                        ZStack(alignment: .topLeading) {
                            RoundedRectangle(cornerRadius: 4).fill(.primary.opacity(0.06))
                                .frame(width: SnapPreview.screen.width, height: SnapPreview.screen.height)
                            RoundedRectangle(cornerRadius: 2)
                                .fill(emphasized ? Color.accentColor : Color.primary.opacity(0.42))
                                .frame(width: frame.width - 4, height: frame.height - 4)
                                .offset(x: frame.minX + 2, y: frame.minY + 2)
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: 4).strokeBorder(
                                selected ? Color.accentColor : Color.primary.opacity(0.25), lineWidth: selected ? 1.5 : 1)
                        )
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(position.hint)
                    .accessibilityLabel(position.name)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .onHover { inside in
                        if inside { hovered = position } else if hovered == position { hovered = nil }
                    }
                }
            }
        }.padding(.vertical, 6)
    }
}
