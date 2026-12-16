import AppKit
import Carbon.HIToolbox
import SwiftUI

@MainActor
final class SwitchPanel: NSObject, NSWindowDelegate {
    private let panel: PickerWindow
    private let model: PickerModel
    private let holdOption: Bool
    private let showsPreviews: Bool
    private let columns: Int
    private var finished = false
    private var confirmed = false
    private var focusFailed = false

    init(candidates: [SwitchCandidate], initialIndex: Int, area: CGRect, holdOption: Bool, showPreviews: Bool) {
        model = PickerModel(candidates: candidates, selected: initialIndex)
        self.holdOption = holdOption
        showsPreviews = showPreviews && CGPreflightScreenCaptureAccess()

        let padding: CGFloat = 18
        let spacing: CGFloat = 10
        let availableWidth = max(1, area.width - 36)
        let columnCount = max(1, Int((availableWidth - 2 * padding + spacing) / (210 + spacing)))
        columns = min(4, candidates.count, columnCount)
        let width = min(availableWidth, CGFloat(columns) * 224 + CGFloat(columns - 1) * spacing + 2 * padding)
        let cardHeight: CGFloat = showsPreviews ? 166 : 68
        let rows = (candidates.count + columns - 1) / columns
        let offersPreviewAccess = showPreviews && !showsPreviews
        let footerHeight: CGFloat = offersPreviewAccess ? 62 : 31
        let contentHeight = CGFloat(rows) * cardHeight + CGFloat(rows - 1) * spacing + 2 * padding + footerHeight
        let height = min(area.height - 36, contentHeight)
        panel = PickerWindow(
            contentRect: CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        super.init()

        panel.delegate = self
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.level = .modalPanel
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        panel.setAccessibilityLabel("Winch window switcher")
        panel.contentView = NSHostingView(
            rootView: PickerGrid(
                model: model, columns: columns, cardHeight: cardHeight, showsPreviews: showsPreviews,
                offersPreviewAccess: offersPreviewAccess, holdOption: holdOption,
                choose: { [weak self] index in self?.finish(index) }
            )
        )
    }

    func pick() throws(WinchError) -> SwitchCandidate? {
        // A hotkey runner can take longer to launch the picker than it takes to release Option.
        if holdOption && !NSEvent.modifierFlags.contains(.option) { return model.candidates[model.selected] }

        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            let key = event.type == .keyDown ? Int(event.keyCode) : nil
            let shiftHeld = event.modifierFlags.contains(.shift)
            let optionHeld = event.modifierFlags.contains(.option)
            let consumed = MainActor.assumeIsolated { self?.handle(key: key, shiftHeld: shiftHeld, optionHeld: optionHeld) ?? false }
            return consumed ? nil : event
        }
        let releaseTimer: Timer? =
            holdOption
            ? Timer(timeInterval: 0.025, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    if let self, !NSEvent.modifierFlags.contains(.option) { self.finish(self.model.selected) }
                }
            }
            : nil
        if let releaseTimer { RunLoop.main.add(releaseTimer, forMode: .common) }

        let previews = Task { [weak model] in
            guard showsPreviews, let model else { return }
            let identities = model.candidates.map(\.identity)
            let first = identities[model.selected]
            await loadSwitcherPreviews(for: [first] + identities.filter { $0 != first }) { identity, image in
                model.previews[identity] = image
            }
        }
        defer {
            releaseTimer?.invalidate()
            previews.cancel()
            if let monitor { NSEvent.removeMonitor(monitor) }
            panel.orderOut(nil)
        }

        NSApp.finishLaunching()
        // Present inside the event loop so losing focus during launch can stop it.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.finished else { return }
            self.panel.orderFrontRegardless()
            self.panel.makeKey()
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(650)) { [weak self] in
                guard let self, !self.finished, !self.panel.isKeyWindow else { return }
                self.focusFailed = true
                self.finish(nil)
            }
        }
        NSApp.run()
        if focusFailed { throw WinchError("The Winch switcher could not take keyboard focus.") }
        return confirmed ? model.candidates[model.selected] : nil
    }

    func windowDidResignKey(_ notification: Notification) {
        finish(nil)
    }

    private func handle(key: Int?, shiftHeld: Bool, optionHeld: Bool) -> Bool {
        guard let key else {
            if holdOption && !optionHeld { finish(model.selected) }
            return false
        }
        switch key {
        case kVK_Escape: finish(nil)
        case kVK_Return, kVK_ANSI_KeypadEnter: finish(model.selected)
        case kVK_Tab:
            model.advance(shiftHeld ? -1 : 1)
        case kVK_LeftArrow: model.advance(-1)
        case kVK_RightArrow: model.advance(1)
        case kVK_UpArrow: model.moveRow(-columns)
        case kVK_DownArrow: model.moveRow(columns)
        default: return false
        }
        return true
    }

    private func finish(_ index: Int?) {
        guard !finished else { return }
        finished = true
        if let index {
            model.selected = index
            confirmed = true
        }
        NSApp.stop(nil)
        // Wake AppKit when completion came from the release timer.
        if let event = NSEvent.otherEvent(
            with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, subtype: 0, data1: 0, data2: 0
        ) {
            NSApp.postEvent(event, atStart: true)
        }
    }
}

private final class PickerWindow: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
private final class PickerModel: ObservableObject {
    let candidates: [SwitchCandidate]
    @Published var selected: Int
    @Published var previews: [WindowIdentity: CGImage] = [:]

    init(candidates: [SwitchCandidate], selected: Int) {
        self.candidates = candidates
        self.selected = selected
    }

    func advance(_ offset: Int) {
        selected = (selected + offset + candidates.count) % candidates.count
    }

    func moveRow(_ offset: Int) {
        let next = selected + offset
        guard candidates.indices.contains(next) else { return }
        selected = next
    }
}

private struct PickerGrid: View {
    @ObservedObject var model: PickerModel
    let columns: Int
    let cardHeight: CGFloat
    let showsPreviews: Bool
    let offersPreviewAccess: Bool
    let holdOption: Bool
    let choose: (Int) -> Void
    @State private var requestedPreviewAccess = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
                        ForEach(model.candidates.indices, id: \.self) { index in
                            let candidate = model.candidates[index]
                            let isSelected = model.selected == index
                            Button {
                                choose(index)
                            } label: {
                                card(candidate, preview: model.previews[candidate.identity], selected: isSelected)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(candidate.title), \(candidate.applicationName)")
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                            .id(index)
                        }
                    }
                    .padding(18)
                }
                .onChange(of: model.selected, initial: true) { _, selected in reader.scrollTo(selected) }
            }
            if offersPreviewAccess {
                Group {
                    if requestedPreviewAccess {
                        Text("Reopen Winch after allowing access")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    } else {
                        Button("Enable previews") {
                            requestedPreviewAccess = true
                            requestSwitcherPreviewAccess()
                        }
                        .keyboardShortcut("p", modifiers: .command)
                    }
                }
                .frame(height: 31)
            }
            HStack(spacing: 18) {
                Label("Navigate", systemImage: "arrow.left.arrow.right")
                Label(holdOption ? "Release Option to switch" : "Return to switch", systemImage: holdOption ? "option" : "return")
                Text("Esc to cancel")
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(height: 31)
            .padding(.horizontal, 12)
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 19))
        .overlay {
            RoundedRectangle(cornerRadius: 19).strokeBorder(.white.opacity(0.15), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 19))
    }

    private func card(_ candidate: SwitchCandidate, preview: CGImage?, selected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if showsPreviews {
                ZStack {
                    RoundedRectangle(cornerRadius: 7).fill(.black.opacity(0.28))
                    if let preview {
                        Image(decorative: preview, scale: 1).resizable().scaledToFit()
                    } else {
                        appIcon(candidate, size: 38)
                    }
                }
                .frame(height: 108)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)
            }
            HStack(spacing: 8) {
                appIcon(candidate, size: showsPreviews ? 25 : 34).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(candidate.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    if candidate.title != candidate.applicationName {
                        Text(candidate.applicationName).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.mint) }
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, minHeight: cardHeight, maxHeight: cardHeight)
        .background(selected ? Color.mint.opacity(0.15) : Color.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 11))
        .overlay {
            RoundedRectangle(cornerRadius: 11)
                .strokeBorder(selected ? Color.mint : Color.white.opacity(0.1), lineWidth: selected ? 2 : 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 11))
        .help(candidate.title)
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
