import SwiftUI

private struct CardHighlight: ViewModifier {
    let selected: Bool
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9)
        let accent = Color(nsColor: .controlAccentColor)
        content
            .background {
                shape.fill(accent.opacity(selected ? 0.14 : 0))
                shape.fill(.primary.opacity(hovered ? 0.08 : 0))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: hovered)
                shape.strokeBorder(selected ? accent : .clear, lineWidth: 2)
            }
            .contentShape(shape)
            .onHover { hovered = $0 }
    }
}

struct PickerGrid: View {
    private static let panelCornerRadius: CGFloat = 19
    private static let panelBorderOpacity = 0.15
    private static let thumbnailCornerRadius: CGFloat = 4
    private static let thumbnailBackgroundOpacity = 0.32

    @ObservedObject var model: PickerModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let hold: SwitchHold?
    let choose: (Int) -> Void
    private var layout: SwitchPanelLayout { model.layout }

    var body: some View {
        VStack(spacing: 0) {
            if model.displayedIndices.isEmpty {
                Text("No matching windows")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if layout.requiresScrolling || (model.requiresConfirmation && !model.editingAlias) {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: layout.spacing) { rows }
                            .padding(layout.padding)
                    }
                    .scrollIndicators(.hidden)
                    .onScrollGeometryChange(for: Range<CGFloat>.self) { geometry in
                        geometry.visibleRect.minY..<geometry.visibleRect.maxY
                    } action: { _, bounds in
                        model.updateViewport(bounds)
                    }
                    .onChange(of: model.scrollSelection, initial: true) { _, selection in
                        if let selection { reader.scrollTo(selection.rowStart) }
                    }
                }
            } else {
                VStack(spacing: layout.spacing) { rows }
                    .padding(layout.padding)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            HStack(spacing: 18) {
                if let hold, !model.requiresConfirmation {
                    let candidate = model.candidates[model.selected]
                    let minimize = candidate.minimized ? "Restore" : "Minimize"
                    let hide = candidate.hidden ? "Unhide" : "Hide"
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 18) {
                            Label("Release \(hold.label) to switch", systemImage: hold.symbol)
                            Text("S to search")
                            Text("A to edit aliases")
                            Text("M to \(minimize.lowercased())")
                            Text("H to \(hide.lowercased())")
                            Text("W to close")
                            Text("Q to quit app")
                        }.fixedSize()
                        Text("S Search    A Alias    M \(minimize)    H \(hide)    W Close    Q Quit").fixedSize()
                        Text("S Search   A Alias   M \(minimize)   H \(hide)")
                    }
                } else {
                    Label("Return to switch", systemImage: "return")
                    if let hold {
                        Label("A to edit aliases", systemImage: hold.symbol)
                    } else {
                        Text("Type to search")
                    }
                }
                Text("Esc to cancel")
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(height: layout.footerHeight)
            .padding(.horizontal, 12)
            .opacity(model.showsSearchField || model.editingAlias ? 0 : 1)
            .accessibilityHidden(model.showsSearchField)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(!model.editingAlias)
        .accessibilityHidden(model.editingAlias)
        .background(.black.opacity(model.editingAlias ? 0.12 : 0))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Self.panelCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Self.panelCornerRadius).strokeBorder(.white.opacity(Self.panelBorderOpacity), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: Self.panelCornerRadius))
    }

    private var rows: some View {
        ForEach(layout.rows, id: \.lowerBound) { row in
            HStack(alignment: .top, spacing: layout.spacing) {
                ForEach(row, id: \.self) { index in
                    card(at: index)
                }
            }
            .id(row.lowerBound)
        }
    }

    private func card(at index: Int) -> some View {
        let candidateIndex = model.displayedIndices[index]
        let candidate = model.candidates[candidateIndex]
        let card = layout.cards[index]
        let selected = model.selected == candidateIndex
        let aliases = (model.aliases[candidate.identity] ?? []).joined(separator: " · ")
        let suffix = aliases.isEmpty ? "" : " — " + aliases
        return Button {
            choose(candidateIndex)
        } label: {
            Group {
                if layout.style == .icons {
                    VStack(spacing: 4) {
                        appIcon(candidate, size: aliases.isEmpty ? 60 : 46)
                        HStack(spacing: 4) {
                            Text(candidate.title).font(.system(size: 11, weight: .medium)).lineLimit(1)
                            indicators(candidate)
                        }
                        if !aliases.isEmpty { aliasLabel(aliases) }
                    }
                } else {
                    VStack(alignment: .leading, spacing: layout.cardInset) {
                        HStack(spacing: 6) {
                            appIcon(candidate, size: card.preview == nil ? 24 : 18)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(candidate.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                if card.preview == nil && !aliases.isEmpty { aliasLabel(aliases) }
                            }
                            indicators(candidate)
                        }
                        .frame(maxWidth: .infinity, minHeight: layout.titleHeight, alignment: .leading)
                        if let size = card.preview {
                            thumbnail(candidate, size: size)
                                .frame(maxWidth: .infinity)
                                .overlay(alignment: .bottomLeading) {
                                    if !aliases.isEmpty {
                                        aliasLabel(aliases).padding(.horizontal, 5).padding(.vertical, 2)
                                            .allowsHitTesting(!model.editingAlias)
                                            .accessibilityHidden(model.editingAlias)
                                            .background(.black.opacity(model.editingAlias ? 0.12 : 0))
                                            .background(.regularMaterial, in: Capsule()).padding(4)
                                    }
                                }
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            .padding(layout.cardInset)
            .frame(width: card.width, height: card.height)
            .modifier(CardHighlight(selected: selected))
        }
        .opacity(model.editingAlias && !selected ? 0.7 : 1)
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(candidate.accessibilityLabel + suffix)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(candidate.title + suffix)
    }

    private func aliasLabel(_ names: String) -> some View {
        Text(names).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
    }

    @ViewBuilder
    private func indicators(_ candidate: SwitchCandidate) -> some View {
        if layout.style != .icons && (candidate.hiddenOrMinimized || candidate.inactiveDesktopNumber != nil) {
            Spacer(minLength: 0)
        }
        if candidate.minimized {
            Image(systemName: "chevron.down").foregroundStyle(.secondary)
        }
        if candidate.hidden {
            Image(systemName: "eye.slash").foregroundStyle(.secondary)
        }
        if let number = candidate.inactiveDesktopNumber {
            if number <= 50 {
                Image(systemName: "\(number).circle")
                    .font(.system(size: 14))
                    .frame(width: 16, height: 16)
                    .foregroundStyle(.secondary)
            } else {
                Text(String(number))
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .padding(.horizontal, 4)
                    .frame(height: 16)
                    .overlay(Capsule().strokeBorder(lineWidth: 1))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
    }

    private func thumbnail(_ candidate: SwitchCandidate, size: CGSize) -> some View {
        let preview = model.previews[candidate.identity]
        return ZStack {
            Color(cgColor: switchPreviewMatte).opacity(Self.thumbnailBackgroundOpacity)
            if let preview {
                SwitchThumbnail(image: preview, duration: reduceMotion ? 0 : pickerTransitionDuration)
                    .frame(width: size.width, height: size.height)
                    .transition(reduceMotion ? .identity : .opacity)
            } else {
                appIcon(candidate, size: min(52, size.width * 0.6, size.height * 0.6))
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: Self.thumbnailCornerRadius))
        .animation(reduceMotion ? nil : .easeOut(duration: pickerTransitionDuration), value: preview != nil)
        .id(candidate.identity)
    }

    private func appIcon(_ candidate: SwitchCandidate, size: CGFloat) -> some View {
        Group {
            if let icon = candidate.icon {
                Image(nsImage: icon).resizable().scaledToFit()
            } else {
                Image(systemName: "macwindow").resizable().scaledToFit().foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
    }
}

private struct SwitchThumbnail: NSViewRepresentable {
    let image: CGImage
    let duration: TimeInterval

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = CALayer()
        layer.contentsGravity = .resizeAspect
        layer.backgroundColor = switchPreviewMatte
        layer.contents = image
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        guard let layer = view.layer, (layer.contents as AnyObject?) !== image else { return }
        // Commit the final image up front. Finishing the fade needs no view swap.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let previous = layer.contents
        layer.contents = image
        if let previous, duration > 0 {
            let fade = CABasicAnimation(keyPath: "contents")
            fade.fromValue = previous
            fade.toValue = image
            fade.duration = duration
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(fade, forKey: "contents")
        } else {
            layer.removeAnimation(forKey: "contents")
        }
        CATransaction.commit()
    }
}
