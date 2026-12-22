import AppKit
import Carbon.HIToolbox
import SwiftUI
import Winch

private let pickerTransitionDuration: TimeInterval = 0.12

enum SwitchHeldKey: String {
    case search = "s"
    case minimize = "m"
    case hide = "h"
    case close = "w"
    case quit = "q"
    case ignoreRepeat

    static func action(_ character: String?, holding: Bool, searching: Bool, repeating: Bool) -> Self? {
        guard holding, !searching, let character, let key = Self(rawValue: character.lowercased()) else { return nil }
        return repeating ? .ignoreRepeat : key
    }
}

@MainActor
final class SwitchPanel: NSObject, NSWindowDelegate, NSSearchFieldDelegate {
    private static let modifierReleasePollInterval: TimeInterval = 0.1
    private static let modifierReleasePollTolerance: TimeInterval = 0.02
    private static let keyboardFocusTimeout: DispatchTimeInterval = .milliseconds(650)

    // A quick modifier release can commit the selection without creating a window.
    private(set) lazy var panel: NSPanel = makePanel()
    private let model: PickerModel
    private let hold: SwitchHold?
    private let cycles: SwitchCycleSocket?
    private let showsPreviews: Bool
    private var layout: SwitchPanelLayout { model.fullLayout }
    private let backingScale: CGFloat
    private let fadeDuration: TimeInterval
    private var searchField: NSSearchField?
    private var searchTriggerKey: Int?
    private var pendingAction: SwitchAction?
    private var confirmation: Task<Void, Never>?
    private var previewSession: SwitchPreviewSession?
    private var finished = false
    private var confirmedIndex: Int?
    private var focusFailed = false
    private var selectionHandoff: (@MainActor (SwitchCandidate) throws(WinchError) -> Void)?
    private var handoffError: WinchError?

    var selectedIndex: Int { model.selected }
    var shouldRestoreFocus: Bool { !model.skipRelease }

    init(
        candidates: [SwitchCandidate], initialOffset: Int, area: CGRect, hold: SwitchHold?, showPreviews: Bool,
        thumbnailWidth: CGFloat = CGFloat(SwitchCommand.defaultThumbnailWidth), backingScale: CGFloat = 1,
        fadeDuration: TimeInterval = 0, cycles: SwitchCycleSocket? = nil, style: SwitchStyle = .thumbnails, byApplication: Bool = false
    ) {
        model = PickerModel(
            candidates: candidates, selected: 0, area: area, thumbnailWidth: showPreviews ? thumbnailWidth : nil,
            style: style, isSearching: hold == nil, byApplication: byApplication)
        model.advance(initialOffset)
        self.hold = hold
        self.cycles = cycles
        showsPreviews = showPreviews
        self.backingScale = backingScale
        self.fadeDuration = fadeDuration
        super.init()
    }

    private func makePanel() -> NSPanel {
        let panel = PickerWindow(
            contentRect: layout.frame,
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.delegate = self
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        panel.level = .modalPanel
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        panel.setAccessibilityLabel("Winch window switcher")
        return panel
    }

    private func installContent() {
        let host = NSHostingView(
            rootView: PickerGrid(
                model: model, hold: hold,
                choose: { [weak self] index in self?.finish(index) }
            )
        )
        host.sizingOptions = []
        let container = NSView(frame: CGRect(origin: .zero, size: layout.frame.size))
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        if model.isSearching { searchField = installSearchField(in: container) }
        panel.contentView = container
    }

    private var searchFieldFrame: CGRect {
        let width = max(1, min(320, panel.frame.width - 2 * layout.padding))
        return CGRect(x: (panel.frame.width - width) / 2, y: 12, width: width, height: 24)
    }

    func windowDidResize(_ notification: Notification) {
        searchField?.frame = searchFieldFrame
    }

    private func installSearchField(in container: NSView) -> NSSearchField {
        let search = NSSearchField(frame: searchFieldFrame)
        search.placeholderString = "Search windows"
        search.setAccessibilityLabel("Search windows")
        search.alphaValue = 0
        search.delegate = self
        container.addSubview(search)
        return search
    }

    private var shouldFade: Bool {
        fadeDuration > 0 && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func presentPanel() {
        let fadesIn = shouldFade
        if fadesIn { panel.alphaValue = 0 }
        panel.orderFrontRegardless()
        panel.makeKey()
        if model.isSearching, let searchField { panel.makeFirstResponder(searchField) }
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
            drainCycles()
        }

        let panel = self.panel
        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            let key = Int(event.keyCode)
            let flags = event.modifierFlags
            let type = event.type
            let character = type == .keyDown ? event.charactersIgnoringModifiers : nil
            let repeats = type == .keyDown && event.isARepeat
            let consumed = MainActor.assumeIsolated {
                guard let self, !self.finished else { return false }
                if type == .flagsChanged {
                    if let hold = self.hold, self.isReleaseKey(key, for: hold), !flags.contains(hold.modifier) {
                        self.finishHeldSelection()
                    }
                    return false
                }
                if self.searchTriggerKey == key {
                    if repeats { return true }
                    self.searchTriggerKey = nil
                    if type == .keyUp { return true }
                }
                guard type == .keyDown else { return false }
                if let hold = self.hold,
                    let action = SwitchHeldKey.action(
                        character, holding: flags.contains(hold.modifier), searching: self.model.isSearching, repeating: repeats)
                {
                    switch action {
                    case .search: self.beginHeldSearch(key: key)
                    case .close, .quit, .minimize, .hide:
                        if let request = self.model.request(for: action) { self.perform(request) }
                    case .ignoreRepeat: break
                    }
                    return true
                }
                return self.handle(key: key, shiftHeld: flags.contains(.shift))
            }
            return consumed ? nil : event
        }
        let releaseTimer = hold.map { hold in
            cycles?.monitor { [weak self] in
                guard let self, !self.finished else { return }
                if self.model.isSearching || modifierFlags().contains(hold.modifier) {
                    self.drainCycles()
                } else {
                    self.finishHeldSelection()
                }
            }
            // The local flagsChanged monitor handles the normal release. Check
            // physical state occasionally in case AppKit misses that event.
            let timer = Timer(timeInterval: Self.modifierReleasePollInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.model.isSearching else { return }
                    if !modifierFlags().contains(hold.modifier) { self.finishHeldSelection() }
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
            // The modifier can be released while AppKit creates the panel.
            if let hold = self.hold, !self.model.isSearching, !modifierFlags().contains(hold.modifier) {
                self.finishHeldSelection()
                return
            }
            self.preparePreviews()
            self.previewSession?.start()
            if showPanel {
                self.installContent()
                self.presentPanel()
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.keyboardFocusTimeout) { [weak self] in
                    guard let self, !self.finished, !self.panel.isKeyWindow else { return }
                    self.focusFailed = true
                    self.finish(nil, animated: false)
                }
            }
        }
        NSApp.run()
        if focusFailed { throw WinchError("The Winch switcher could not take keyboard focus.") }
        return confirmedIndex.map { model.candidates[$0] }
    }

    func appendRecovered(_ windows: [SwitchCandidate]) {
        guard !finished, model.appendRecovered(windows) else { return }
        refreshLayout()
    }

    private func perform(_ action: SwitchAction) {
        guard pendingAction == nil else { return }
        let candidate = model.candidates[model.selected]
        pendingAction = action
        confirmation = Task.immediate { [weak self] in
            let outcome = await action.perform(on: candidate)
            guard let self, !self.finished else { return }
            self.pendingAction = nil
            // An accepted close or quit may still be waiting on a save prompt.
            if outcome == .rejected {
                NSSound.beep()
                return
            }
            switch action {
            case .close, .quit:
                guard outcome == .confirmed else { return }
                if self.model.remove(action) { self.refreshLayout() } else { self.finish(nil) }
            case .minimize, .hide:
                // Apply queued navigation before deciding whether to advance automatically.
                self.drainCycles()
                self.model.updateVisibility(action, confirmed: outcome == .confirmed)
            }
        }
    }

    private func refreshLayout() {
        if panel.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = pickerTransitionDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(layout.frame, display: true)
            }
        } else {
            panel.setFrame(layout.frame, display: true)
        }
        preparePreviews()
    }

    private func preparePreviews() {
        guard showsPreviews, !finished else { return }
        let candidates = model.candidates
        let requests = candidates.indices.compactMap { index -> SwitchPreviewRequest? in
            guard let size = layout.cards[index].preview else { return nil }
            let candidate = candidates[index]
            return SwitchPreviewRequest(
                identity: candidate.identity,
                pixelSize: CGSize(width: size.width * backingScale, height: size.height * backingScale),
                visibility: candidate.hiddenOrMinimized ? .hiddenOrMinimized : (candidate.otherDesktop ? .otherDesktop : .onScreen),
                wasFocused: candidate.wasFocused
            )
        }
        let selected = candidates[model.selected].identity
        let (visible, nearby) = model.previewViewport
        if let previewSession {
            previewSession.update(requests: requests, visible: visible, prefetch: nearby, selected: selected)
            return
        }
        let session = SwitchPreviewSession(requests: requests, visible: visible, prefetch: nearby, selected: selected) { [weak model] in
            model?.previews = $0
        }
        previewSession = session
        if !session.openingPreviews.isEmpty { model.previews = session.openingPreviews }
        model.viewportChanged = { [weak session] visible, nearby in
            session?.setViewport(visible: visible, prefetch: nearby)
        }
        model.selectionChanged = { [weak session] identity in session?.select(identity) }
    }

    func windowDidResignKey(_ notification: Notification) {
        finish(nil, animated: false)
    }

    func controlTextDidChange(_ notification: Notification) {
        if let searchField {
            revealSearchField(searchField)
            model.query = searchField.stringValue
        }
    }

    private func isReleaseKey(_ key: Int, for hold: SwitchHold) -> Bool {
        switch hold {
        case .command: key == kVK_Command || key == kVK_RightCommand
        case .option: key == kVK_Option || key == kVK_RightOption
        }
    }

    private func drainCycles() {
        guard let cycles else { return }
        model.advance(cycles.drain())
    }

    private func finishHeldSelection() {
        guard !finished, !model.isSearching else { return }
        switch pendingAction {
        case .minimize, .hide:
            // Keep the socket drained while the release timer waits for confirmation.
            drainCycles()
        default:
            model.advance(cycles?.finish() ?? 0)
            finish(model.skipRelease ? nil : model.selected)
        }
    }

    private func beginHeldSearch(key: Int) {
        guard let container = panel.contentView else { return }
        searchTriggerKey = key
        model.isSearching = true
        let search = installSearchField(in: container)
        searchField = search
        revealSearchField(search)
        panel.makeFirstResponder(search)
    }

    private func revealSearchField(_ field: NSSearchField) {
        guard !model.showsSearchField else { return }
        model.showsSearchField = true
        field.alphaValue = 1
    }

    private func handle(key: Int, shiftHeld: Bool) -> Bool {
        if model.isSearching, let editor = panel.firstResponder as? NSTextView, editor.isFieldEditor {
            if editor.hasMarkedText() { return false }
            if !model.query.isEmpty, key == kVK_LeftArrow || key == kVK_RightArrow { return false }
        }
        switch key {
        case kVK_Escape: finish(nil)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if !model.displayedIndices.isEmpty { finish(model.selected) }
        case kVK_Tab:
            model.advance(shiftHeld ? -1 : 1)
        case kVK_LeftArrow, kVK_RightArrow:
            model.advance(key == kVK_LeftArrow ? -1 : 1)
        case kVK_UpArrow: model.moveRow(-1)
        case kVK_DownArrow: model.moveRow(1)
        default: return false
        }
        return true
    }

    private func finish(_ index: Int?, animated: Bool = true) {
        guard !finished else { return }
        finished = true
        confirmation?.cancel()
        // Releasing the modifier while the app is closing must not refocus it.
        let index = index.flatMap { pendingAction?.includes(model.candidates[$0].identity) == true ? nil : $0 }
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

private struct WindowSearchField {
    let text: String
    let words: [Substring]

    init(_ value: String) {
        text = Self.normalize(value)
        words = text.split { !$0.isLetter && !$0.isNumber }
    }

    static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }

    func matchCost(for term: Substring) -> Int? {
        if words.contains(term) { return 0 }
        if words.contains(where: { $0.hasPrefix(term) }) { return 1 }
        return text.contains(term) ? 2 : nil
    }

    func containsPhrase(_ terms: [Substring]) -> Bool {
        guard terms.count > 1, words.count >= terms.count else { return false }
        return (0...(words.count - terms.count)).contains { index in
            words[index..<(index + terms.count)].elementsEqual(terms)
        }
    }
}

@MainActor
final class PickerModel: ObservableObject {
    private(set) var candidates: [SwitchCandidate]
    private let byApplication: Bool
    private var siblings: [SwitchCandidate]
    private var removals: [SwitchAction] = []
    private var restored: Set<WindowIdentity> = []
    private(set) var fullLayout: SwitchPanelLayout
    private lazy var searchFields = candidates.map(Self.searchField)

    private nonisolated static func searchField(_ candidate: SwitchCandidate) -> (WindowSearchField, WindowSearchField) {
        (WindowSearchField(candidate.title), WindowSearchField(candidate.applicationName))
    }
    private(set) var displayedIndices: [Int]
    private(set) var layout: SwitchPanelLayout
    @Published var isSearching: Bool
    @Published var showsSearchField = false
    @Published var query = "" {
        didSet {
            filterCandidates()
            notifyViewportChanged()
        }
    }
    // A card can be replaced in place, or remain minimized after unhiding.
    private var visibilityChange: (action: SwitchAction, confirmed: Bool)?
    var skipRelease: Bool {
        guard let change = visibilityChange else { return false }
        let candidate = candidates[selected]
        return change.confirmed ? candidate.hiddenOrMinimized : change.action.includes(candidate.identity)
    }
    @Published var selected: Int {
        didSet {
            if oldValue != selected {
                visibilityChange = nil
                selectionChanged?(candidates[selected].identity)
            }
        }
    }
    @Published var previews: [WindowIdentity: CGImage] = [:]
    var selectionChanged: ((WindowIdentity) -> Void)?
    var viewportChanged: (([WindowIdentity], [WindowIdentity]) -> Void)?
    private var viewport: Range<CGFloat>?

    var visibleSelection: WindowIdentity? {
        guard let position = selectedPosition else { return nil }
        if layout.requiresScrolling {
            guard let viewport, layout.isVisible(position, in: viewport) else { return nil }
        }
        return candidates[selected].identity
    }

    func request(for key: SwitchHeldKey) -> SwitchAction? {
        guard let id = visibleSelection else { return nil }
        switch key {
        case .close: return .close(id)
        case .quit: return .quit(id.pid)
        case .minimize: return .minimize(id, !candidates[selected].minimized)
        case .hide: return .hide(id.pid, !candidates[selected].hidden)
        default: return nil
        }
    }

    func updateVisibility(_ action: SwitchAction, confirmed: Bool = true) {
        let affectsSelection = action.includes(candidates[selected].identity)
        if affectsSelection { visibilityChange = (action, confirmed) }
        // A timed-out request may still take effect. Don't undo it on release.
        guard confirmed else { return }
        objectWillChange.send()
        let movedOffscreen: Bool
        switch action {
        case .minimize(let id, let minimized):
            guard let index = candidates.firstIndex(where: { $0.identity == id }) else { return }
            candidates[index].minimized = minimized
            if !minimized { restored.insert(id) }
            movedOffscreen = minimized
        case .hide(let pid, let hidden):
            for i in candidates.indices where candidates[i].identity.pid == pid { candidates[i].hidden = hidden }
            for i in siblings.indices where siblings[i].identity.pid == pid { siblings[i].hidden = hidden }
            movedOffscreen = hidden
        default: return
        }
        guard affectsSelection, movedOffscreen else { return }
        for offset in displayedIndices.indices.dropFirst() {
            let next = index(after: offset)
            if !candidates[next].hiddenOrMinimized {
                selected = next
                return
            }
        }
    }

    private var visibleRows: Range<Int> {
        guard layout.requiresScrolling else { return layout.rows.indices }
        if let viewport { return layout.visibleRows(in: viewport) }
        return layout.initialVisibleRows(around: selectedPosition ?? 0)
    }

    var previewViewport: (visible: [WindowIdentity], prefetch: [WindowIdentity]) {
        let rows = visibleRows
        func identity(at index: Int) -> WindowIdentity { candidates[displayedIndices[index]].identity }
        let visible = layout.rows[rows].flatMap { $0 }.map { identity(at: $0) }
        let nearby = layout.adjacentPreviewIndices(to: rows).map { identity(at: $0) }
        return (visible, nearby)
    }

    func updateViewport(_ bounds: Range<CGFloat>) {
        let previous = visibleRows
        viewport = bounds
        if previous != visibleRows { notifyViewportChanged() }
    }

    private func notifyViewportChanged() {
        guard let viewportChanged else { return }
        let (visible, nearby) = previewViewport
        viewportChanged(visible, nearby)
    }

    private static func group(
        _ windows: [SwitchCandidate], byApplication: Bool, existing: [SwitchCandidate] = []
    ) -> (cards: [SwitchCandidate], siblings: [SwitchCandidate]) {
        guard byApplication else { return (windows, []) }
        var represented = Set(existing.map { $0.identity.pid })
        var cards: [SwitchCandidate] = []
        var siblings: [SwitchCandidate] = []
        for window in windows {
            if represented.insert(window.identity.pid).inserted {
                cards.append(window)
            } else {
                siblings.append(window)
            }
        }
        return (cards, siblings)
    }

    init(
        candidates windows: [SwitchCandidate], selected: Int, area: CGRect, thumbnailWidth: CGFloat?,
        style: SwitchStyle = .thumbnails, isSearching: Bool = true, byApplication: Bool = false
    ) {
        self.byApplication = byApplication
        let (candidates, siblings) = Self.group(windows, byApplication: byApplication)
        self.siblings = siblings
        self.candidates = candidates
        self.selected = candidates.indices.contains(selected) ? selected : 0
        self.isSearching = isSearching
        let layout = SwitchPanelLayout(area: area, windows: candidates.map(\.size), thumbnailWidth: thumbnailWidth, style: style)
        self.layout = layout
        fullLayout = layout
        displayedIndices = Array(candidates.indices)
    }

    func appendRecovered(_ windows: [SwitchCandidate]) -> Bool {
        // A window seen mid-animation may now be minimized. Keep explicit restores.
        let minimized = Set(windows.filter(\.minimized).map(\.identity)).subtracting(restored)
        if !minimized.isEmpty {
            objectWillChange.send()
            for i in candidates.indices where minimized.contains(candidates[i].identity) { candidates[i].minimized = true }
            for i in siblings.indices where minimized.contains(siblings[i].identity) { siblings[i].minimized = true }
        }
        var known = Set((candidates + siblings).map(\.identity))
        // Recovery can have read a window just before W or Q removed it.
        let recovered = windows.filter { window in
            known.insert(window.identity).inserted && !removals.contains { $0.includes(window.identity) }
        }
        let (missing, extra) = Self.group(recovered, byApplication: byApplication, existing: candidates)
        siblings += extra
        guard !missing.isEmpty else { return false }
        objectWillChange.send()
        searchFields += missing.map(Self.searchField)
        candidates += missing
        reflow()
        return true
    }

    // Keep the same selection if it survived, otherwise prefer the following window.
    func remove(_ removal: SwitchAction) -> Bool {
        if case .close(let id) = removal, let slot = candidates.firstIndex(where: { $0.identity == id }),
            let next = siblings.firstIndex(where: { $0.identity.pid == id.pid })
        {
            objectWillChange.send()
            removals.append(removal)
            candidates[slot] = siblings.remove(at: next)
            searchFields[slot] = Self.searchField(candidates[slot])
            reflow()
            return true
        }
        siblings.removeAll { removal.includes($0.identity) }
        let remaining = candidates.indices.filter { !removal.includes(candidates[$0].identity) }
        guard let last = remaining.indices.last else { return false }
        removals.append(removal)
        let next = remaining.firstIndex { $0 >= selected } ?? last
        candidates = remaining.map { candidates[$0] }
        searchFields = candidates.map(Self.searchField)
        selected = next
        reflow()
        return true
    }

    private func reflow() {
        fullLayout = fullLayout.reflow(windows: candidates.map(\.size))
        filterCandidates(keepSelection: true)
    }

    private func filterCandidates(keepSelection: Bool = false) {
        let terms = WindowSearchField.normalize(query).split(whereSeparator: \.isWhitespace)
        if terms.isEmpty {
            displayedIndices = Array(candidates.indices)
            layout = fullLayout
            return
        }

        let phrase = terms.joined(separator: " ")
        let matches = searchFields.enumerated().compactMap { index, fields -> (index: Int, phraseCost: Int, termCost: Int)? in
            let (title, app) = fields
            if title.text == phrase || app.text == phrase { return (index, 0, 0) }
            var termCost = 0
            for term in terms {
                let costs = [title.matchCost(for: term), app.matchCost(for: term)].compactMap { $0 }
                guard let cost = costs.min() else { return nil }
                termCost += cost
            }
            let phraseCost = title.containsPhrase(terms) || app.containsPhrase(terms) ? 1 : 2
            return (index, phraseCost, termCost)
        }.sorted {
            ($0.phraseCost, $0.termCost, $0.index) < ($1.phraseCost, $1.termCost, $1.index)
        }.map(\.index)
        if keepSelection || displayedIndices != matches {
            layout =
                matches.elementsEqual(candidates.indices)
                ? fullLayout : fullLayout.reflow(windows: matches.map { candidates[$0].size }, maximumWidth: fullLayout.frame.width)
        }
        displayedIndices = matches
        if keepSelection && matches.contains(selected) { return }
        if let first = matches.first, selected != first { selected = first }
    }

    var selectedPosition: Int? {
        if query.isEmpty { return selected }
        return displayedIndices.firstIndex(of: selected)
    }

    struct ScrollSelection: Equatable {
        let position: Int
        let rowStart: Int
        let query: String
    }

    var scrollSelection: ScrollSelection? {
        // Closing a card can repack the rows without changing the selected index.
        guard let position = selectedPosition, let row = layout.rows.first(where: { $0.contains(position) }) else { return nil }
        return ScrollSelection(position: position, rowStart: row.lowerBound, query: query)
    }

    func moveRow(_ offset: Int) {
        if let position = selectedPosition, let next = layout.adjacentCard(from: position, rowOffset: offset) {
            selected = displayedIndices[next]
        }
    }

    func advance(_ offset: Int) {
        let next = index(after: offset)
        if selected != next { selected = next }
    }

    func index(after offset: Int) -> Int {
        guard let position = selectedPosition else { return selected }
        let count = displayedIndices.count
        return displayedIndices[(position + offset % count + count) % count]
    }
}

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

private struct PickerGrid: View {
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
            } else if layout.requiresScrolling || model.isSearching {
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
                if let hold, !model.isSearching {
                    let candidate = model.candidates[model.selected]
                    let minimize = candidate.minimized ? "Restore" : "Minimize"
                    let hide = candidate.hidden ? "Unhide" : "Hide"
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 18) {
                            Label("Release \(hold.label) to switch", systemImage: hold.symbol)
                            Text("S to search")
                            Text("M to \(minimize.lowercased())")
                            Text("H to \(hide.lowercased())")
                            Text("W to close")
                            Text("Q to quit app")
                        }.fixedSize()
                        Text("S Search    M \(minimize)    H \(hide)    W Close    Q Quit").fixedSize()
                        Text("S Search   M \(minimize)   H \(hide)")
                    }
                } else {
                    Label("Return to switch", systemImage: "return")
                    Text("Type to search")
                }
                Text("Esc to cancel")
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(height: layout.footerHeight)
            .padding(.horizontal, 12)
            .opacity(model.showsSearchField ? 0 : 1)
            .accessibilityHidden(model.showsSearchField)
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
        let candidateIndex = model.displayedIndices[index]
        let candidate = model.candidates[candidateIndex]
        let card = layout.cards[index]
        let selected = model.selected == candidateIndex
        return Button {
            choose(candidateIndex)
        } label: {
            Group {
                if layout.style == .icons {
                    VStack(spacing: 4) {
                        appIcon(candidate, size: 60)
                        HStack(spacing: 4) {
                            Text(candidate.title).font(.system(size: 11, weight: .medium)).lineLimit(1)
                            indicators(candidate)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: layout.cardInset) {
                        HStack(spacing: 6) {
                            appIcon(candidate, size: card.preview == nil ? 24 : 18)
                            Text(candidate.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                            indicators(candidate)
                        }
                        .frame(maxWidth: .infinity, minHeight: layout.titleHeight, alignment: .leading)
                        if let size = card.preview {
                            thumbnail(candidate, size: size)
                                .frame(maxWidth: .infinity)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            .padding(layout.cardInset)
            .frame(width: card.width, height: card.height)
            .modifier(CardHighlight(selected: selected))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(candidate.accessibilityLabel)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(candidate.title)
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
