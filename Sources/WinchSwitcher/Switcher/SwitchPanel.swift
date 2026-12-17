import AppKit
import Carbon.HIToolbox
import SwiftUI
import Winch

@MainActor
final class SwitchPanel: NSObject, NSWindowDelegate {
    private static let modifierReleasePollInterval: TimeInterval = 0.1
    private static let modifierReleasePollTolerance: TimeInterval = 0.02
    private static let keyboardFocusTimeout: DispatchTimeInterval = .milliseconds(650)

    private let panel: PickerWindow
    private let model: PickerModel
    private let hold: SwitchHold?
    private let cycles: SwitchCycleSocket?
    private let showsPreviews: Bool
    private let layout: SwitchPanelLayout
    private let backingScale: CGFloat
    private let fadeDuration: TimeInterval
    private var previewSession: SwitchPreviewSession?
    private var finished = false
    private var confirmedIndex: Int?
    private var focusFailed = false
    private var selectionHandoff: (@MainActor (SwitchCandidate) throws(WinchError) -> Void)?
    private var handoffError: WinchError?

    var selectedIndex: Int { model.selected }

    init(
        candidates: [SwitchCandidate], initialIndex: Int, area: CGRect, hold: SwitchHold?, showPreviews: Bool,
        thumbnailWidth: CGFloat = CGFloat(SwitchCommand.defaultThumbnailWidth), backingScale: CGFloat = 1,
        fadeDuration: TimeInterval = 0, cycles: SwitchCycleSocket? = nil
    ) {
        model = PickerModel(candidates: candidates, selected: initialIndex)
        self.hold = hold
        self.cycles = cycles
        showsPreviews = showPreviews
        self.backingScale = backingScale
        self.fadeDuration = fadeDuration
        layout = SwitchPanelLayout(area: area, windows: candidates.map(\.size), thumbnailWidth: showPreviews ? thumbnailWidth : nil)
        panel = PickerWindow(
            contentRect: layout.frame,
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        super.init()

        panel.delegate = self
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        panel.level = .modalPanel
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        panel.setAccessibilityLabel("Winch window switcher")
    }

    private func installContent() {
        let host = NSHostingView(
            rootView: PickerGrid(
                model: model, layout: layout, hold: hold,
                choose: { [weak self] index in self?.finish(index) }
            )
        )
        host.sizingOptions = []
        let container = NSView(frame: CGRect(origin: .zero, size: layout.frame.size))
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        panel.contentView = container
    }

    private var shouldFade: Bool {
        fadeDuration > 0 && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func presentPanel() {
        let fadesIn = shouldFade
        if fadesIn { panel.alphaValue = 0 }
        panel.orderFrontRegardless()
        panel.makeKey()
        if fadesIn {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = fadeDuration
                panel.animator().alphaValue = 1
            }
        }
    }

    func pick(
        modifierFlags: @escaping @MainActor () -> NSEvent.ModifierFlags = { NSEvent.modifierFlags },
        showPanel: Bool = true,
        onSelection: @escaping @MainActor (SwitchCandidate) throws(WinchError) -> Void
    ) throws(WinchError) -> SwitchCandidate? {
        selectionHandoff = onSelection
        defer { selectionHandoff = nil }
        let selection = try runPicker(modifierFlags: modifierFlags, showPanel: showPanel)
        if let selection { handOff(selection) }
        if let handoffError { throw handoffError }
        return selection
    }

    private func runPicker(
        modifierFlags: @escaping @MainActor () -> NSEvent.ModifierFlags, showPanel: Bool
    ) throws(WinchError) -> SwitchCandidate? {
        if let hold {
            // Hotkey commands can arrive while Winch is still discovering windows.
            if !modifierFlags().contains(hold.modifier) {
                return model.candidates[model.index(after: cycles?.finish() ?? 0)]
            }
            model.advance(cycles?.drain() ?? 0)
        }

        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            let key = Int(event.keyCode)
            let flags = event.modifierFlags
            let flagsChanged = event.type == .flagsChanged
            let consumed = MainActor.assumeIsolated {
                guard let self, !self.finished else { return false }
                if flagsChanged {
                    if let hold = self.hold, self.isReleaseKey(key, for: hold), !flags.contains(hold.modifier) {
                        self.finishHeldSelection()
                    }
                    return false
                }
                return self.handle(key: key, shiftHeld: flags.contains(.shift))
            }
            return consumed ? nil : event
        }
        let releaseTimer = hold.map { hold in
            cycles?.monitor { [weak self] in
                guard let self, !self.finished else { return }
                if modifierFlags().contains(hold.modifier) {
                    self.model.advance(self.cycles?.drain() ?? 0)
                } else {
                    self.finishHeldSelection()
                }
            }
            // The local flagsChanged monitor handles the normal release. Check
            // physical state occasionally in case AppKit misses that event.
            let timer = Timer(timeInterval: Self.modifierReleasePollInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    if !modifierFlags().contains(hold.modifier) { self?.finishHeldSelection() }
                }
            }
            timer.tolerance = Self.modifierReleasePollTolerance
            return timer
        }
        if let releaseTimer { RunLoop.main.add(releaseTimer, forMode: .common) }

        defer {
            releaseTimer?.invalidate()
            cycles?.finish()
            previewSession?.stop()
            if let monitor { NSEvent.removeMonitor(monitor) }
            if panel.isVisible { panel.orderOut(nil) }
        }

        NSApp.finishLaunching()
        // Present inside the event loop so losing focus during launch can stop it.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.finished else { return }
            self.preparePreviews()
            if showPanel {
                self.installContent()
                self.presentPanel()
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.keyboardFocusTimeout) { [weak self] in
                    guard let self, !self.finished, !self.panel.isKeyWindow else { return }
                    self.focusFailed = true
                    self.finish(nil, animated: false)
                }
            }
            self.previewSession?.start()
        }
        NSApp.run()
        if focusFailed { throw WinchError("The Winch switcher could not take keyboard focus.") }
        return confirmedIndex.map { model.candidates[$0] }
    }

    private func preparePreviews() {
        guard showsPreviews, !finished else { return }
        let candidates = model.candidates
        let requests = candidates.indices.compactMap { index -> SwitchPreviewRequest? in
            guard let size = layout.cards[index].preview else { return nil }
            return SwitchPreviewRequest(
                identity: candidates[index].identity,
                pixelSize: CGSize(width: size.width * backingScale, height: size.height * backingScale)
            )
        }
        let selected = model.selected
        let initial = layout.initialPreviewIndices(around: selected).map { candidates[$0].identity }
        let session = SwitchPreviewSession(requests: requests, initial: initial, selected: candidates[selected].identity) { [weak model] in
            model?.previews = $0
        }
        previewSession = session
        model.openingPreviews = Set(session.openingPreviews.keys)
        if !session.openingPreviews.isEmpty { model.previews = session.openingPreviews }
        model.selectionChanged = { [weak session] identity in session?.select(identity) }
    }

    func windowDidResignKey(_ notification: Notification) {
        finish(nil, animated: false)
    }

    private func isReleaseKey(_ key: Int, for hold: SwitchHold) -> Bool {
        switch hold {
        case .command: key == kVK_Command || key == kVK_RightCommand
        case .option: key == kVK_Option || key == kVK_RightOption
        }
    }

    private func finishHeldSelection() {
        guard !finished else { return }
        finish(model.index(after: cycles?.finish() ?? 0))
    }

    private func handle(key: Int, shiftHeld: Bool) -> Bool {
        switch key {
        case kVK_Escape: finish(nil)
        case kVK_Return, kVK_ANSI_KeypadEnter: finish(model.selected)
        case kVK_Tab:
            model.advance(shiftHeld ? -1 : 1)
        case kVK_LeftArrow: model.advance(-1)
        case kVK_RightArrow: model.advance(1)
        case kVK_UpArrow: model.selected = layout.adjacentCard(from: model.selected, rowOffset: -1) ?? model.selected
        case kVK_DownArrow: model.selected = layout.adjacentCard(from: model.selected, rowOffset: 1) ?? model.selected
        default: return false
        }
        return true
    }

    private func finish(_ index: Int?, animated: Bool = true) {
        guard !finished else { return }
        finished = true
        confirmedIndex = index
        cycles?.finish()
        previewSession?.stop()
        previewSession = nil

        if animated && panel.isVisible && shouldFade {
            panel.ignoresMouseEvents = true
            NSAnimationContext.runAnimationGroup { context in
                context.duration = fadeDuration
                panel.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                Task { @MainActor in self?.stopPicking() }
            }
            if let index {
                // Start the handoff outside the key event callback while the panel fades.
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.handOff(self.model.candidates[index])
                }
            }
        } else {
            stopPicking()
        }
    }

    private func handOff(_ selection: SwitchCandidate) {
        guard let selectionHandoff else { return }
        self.selectionHandoff = nil
        do {
            try selectionHandoff(selection)
        } catch {
            handoffError = error
        }
    }

    private func stopPicking() {
        if panel.isVisible { panel.orderOut(nil) }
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
    @Published var selected: Int {
        didSet {
            if oldValue != selected { selectionChanged?(candidates[selected].identity) }
        }
    }
    @Published var previews: [WindowIdentity: CGImage] = [:]
    var openingPreviews: Set<WindowIdentity> = []
    var selectionChanged: ((WindowIdentity) -> Void)?

    init(candidates: [SwitchCandidate], selected: Int) {
        self.candidates = candidates
        self.selected = selected
    }

    func advance(_ offset: Int) {
        let next = index(after: offset)
        if selected != next { selected = next }
    }

    func index(after offset: Int) -> Int {
        (selected + offset % candidates.count + candidates.count) % candidates.count
    }
}

private struct PickerGrid: View {
    private static let panelCornerRadius: CGFloat = 19
    private static let panelBorderOpacity = 0.15
    private static let cardCornerRadius: CGFloat = 9
    private static let selectedCardBackgroundOpacity = 0.14
    private static let thumbnailCornerRadius: CGFloat = 4
    private static let thumbnailBackgroundOpacity = 0.32
    private static let previewFadeDuration: TimeInterval = 0.12

    @ObservedObject var model: PickerModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let layout: SwitchPanelLayout
    let hold: SwitchHold?
    let choose: (Int) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if layout.requiresScrolling {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: layout.spacing) { rows }
                            .padding(layout.padding)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: model.selected, initial: true) { _, selected in
                        if let row = layout.rows.first(where: { $0.contains(selected) }) {
                            reader.scrollTo(row.lowerBound)
                        }
                    }
                }
            } else {
                VStack(spacing: layout.spacing) { rows }
                    .padding(layout.padding)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            HStack(spacing: 18) {
                Label(hold.map { "Release \($0.label) to switch" } ?? "Return to switch", systemImage: hold?.symbol ?? "return")
                Text("Esc to cancel")
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(height: layout.footerHeight)
            .padding(.horizontal, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        let candidate = model.candidates[index]
        let card = layout.cards[index]
        let selected = model.selected == index
        return Button {
            choose(index)
        } label: {
            VStack(alignment: .leading, spacing: layout.cardInset) {
                HStack(spacing: 6) {
                    appIcon(candidate, size: card.preview == nil ? 24 : 18)
                    Text(candidate.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: layout.titleHeight, alignment: .leading)
                if let size = card.preview {
                    thumbnail(candidate, size: size)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                }
            }
            .padding(layout.cardInset)
            .frame(width: card.width, height: card.height)
            .background(
                selected ? Color.mint.opacity(Self.selectedCardBackgroundOpacity) : Color.clear,
                in: RoundedRectangle(cornerRadius: Self.cardCornerRadius)
            )
            .overlay {
                RoundedRectangle(cornerRadius: Self.cardCornerRadius).strokeBorder(selected ? Color.mint : Color.clear, lineWidth: 2)
            }
            .contentShape(RoundedRectangle(cornerRadius: Self.cardCornerRadius))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel("\(candidate.title), \(candidate.applicationName)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(candidate.title)
    }

    private func thumbnail(_ candidate: SwitchCandidate, size: CGSize) -> some View {
        let preview = model.previews[candidate.identity]
        let fade = !reduceMotion && !model.openingPreviews.contains(candidate.identity)
        return ZStack {
            Color(cgColor: switchPreviewMatte).opacity(Self.thumbnailBackgroundOpacity)
            if let preview {
                Image(decorative: preview, scale: 1).resizable().scaledToFit()
                    .transition(fade ? .opacity : .identity)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: Self.thumbnailCornerRadius))
        .animation(fade ? .easeOut(duration: Self.previewFadeDuration) : nil, value: preview != nil)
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
