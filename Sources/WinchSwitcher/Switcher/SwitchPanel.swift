import AppKit
import Carbon.HIToolbox
import SwiftUI
import Winch

let pickerTransitionDuration: TimeInterval = 0.12

enum SwitchHeldKey: String {
    case search = "s"
    case alias = "a"
    case minimize = "m"
    case hide = "h"
    case close = "w"
    case quit = "q"
    case ignoreRepeat

    static func action(_ character: String?, holding: Bool, searching: Bool, repeating: Bool, requiresConfirmation: Bool = false) -> Self? {
        guard holding, !searching, let character, let key = Self(rawValue: character.lowercased()) else { return nil }
        // After editing, keep text entry available without enabling destructive shortcuts.
        if requiresConfirmation && key != .alias && key != .search { return nil }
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
    private var triggerKey: Int?
    private var aliasPanel: NSPanel? {
        didSet { model.editingAlias = aliasPanel != nil }
    }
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
            style: style, requiresConfirmation: hold == nil, byApplication: byApplication)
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
        if model.requiresConfirmation { searchField = installSearchField(in: container) }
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
        if model.requiresConfirmation, let searchField { panel.makeFirstResponder(searchField) }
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
                if self.triggerKey == key {
                    if repeats { return true }
                    self.triggerKey = nil
                    if type == .keyUp { return true }
                }
                guard type == .keyDown else { return false }
                if repeats && (key == kVK_Return || key == kVK_ANSI_KeypadEnter || key == kVK_Escape) { return true }
                guard self.aliasPanel == nil else { return false }
                if let hold = self.hold,
                    let action = SwitchHeldKey.action(
                        character, holding: flags.contains(hold.modifier), searching: self.model.showsSearchField,
                        repeating: repeats, requiresConfirmation: self.model.requiresConfirmation)
                {
                    switch action {
                    case .search: self.beginHeldSearch(key: key)
                    case .alias: self.beginAlias(key: key)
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
                if self.model.requiresConfirmation || modifierFlags().contains(hold.modifier) {
                    self.drainCycles()
                } else {
                    self.finishHeldSelection()
                }
            }
            // The local flagsChanged monitor handles the normal release. Check
            // physical state occasionally in case AppKit misses that event.
            let timer = Timer(timeInterval: Self.modifierReleasePollInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.model.requiresConfirmation else { return }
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
            if let hold = self.hold, !self.model.requiresConfirmation, !modifierFlags().contains(hold.modifier) {
                self.finishHeldSelection()
                return
            }
            self.preparePreviews()
            self.previewSession?.start()
            if showPanel {
                if let aliases = try? Desktop.aliases() { self.model.updateAliases(aliases) }
                self.installContent()
                self.presentPanel()
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.keyboardFocusTimeout) { [weak self] in
                    guard let self, !self.finished, !self.panel.isKeyWindow, self.aliasPanel?.isKeyWindow != true else { return }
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
                // Apply queued navigation before checking which selection the action affects.
                self.drainCycles()
                self.model.updateVisibility(action, confirmed: outcome == .confirmed)
            }
        }
    }

    private func refreshLayout() {
        if aliasPanel != nil {
            preparePreviews()
            return
        }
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
        if aliasPanel != nil, notification.object as? NSWindow === panel { return }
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
        let offset = cycles.drain()
        if aliasPanel == nil { model.advance(offset) }
    }

    private func finishHeldSelection() {
        guard !finished, !model.requiresConfirmation else { return }
        switch pendingAction {
        case .minimize, .hide:
            // Keep the socket drained while the release timer waits for confirmation.
            drainCycles()
        default:
            model.advance(cycles?.finish() ?? 0)
            finish(model.skipRelease ? nil : model.selected)
        }
    }

    private func beginAlias(key: Int) {
        guard pendingAction == nil, let target = model.visibleSelection else { return }
        triggerKey = key
        // Like S, stay in explicit selection mode even after the modifier is released.
        model.requiresConfirmation = true
        let editor = AliasEditor(target: target, title: model.candidates[model.selected].title) { [weak self] in
            guard let self, !self.finished else { return }
            self.dismissAlias()
            if let aliases = try? Desktop.aliases() { self.model.updateAliases(aliases) }
            self.panel.makeKey()
            self.focusSearchField(reveal: false)
        }
        let child = makePanel()
        child.setAccessibilityLabel("Window alias")
        aliasPanel = child
        editor.present(in: child, over: model.aliasEditorFrame(size: editor.bounds.size))
        panel.addChildWindow(child, ordered: .above)
        child.makeKey()
        if !child.isKeyWindow {
            focusFailed = true
            finish(nil, animated: false)
        }
    }

    private func dismissAlias() {
        guard let child = aliasPanel else { return }
        child.delegate = nil
        panel.removeChildWindow(child)
        child.orderOut(nil)
        aliasPanel = nil
        if panel.frame != layout.frame { panel.setFrame(layout.frame, display: true) }
    }

    private func beginHeldSearch(key: Int) {
        triggerKey = key
        model.requiresConfirmation = true
        focusSearchField(reveal: true)
    }

    private func focusSearchField(reveal: Bool) {
        guard let container = panel.contentView else { return }
        let search = searchField ?? installSearchField(in: container)
        searchField = search
        if reveal { revealSearchField(search) }
        panel.makeFirstResponder(search)
    }

    private func revealSearchField(_ field: NSSearchField) {
        guard !model.showsSearchField else { return }
        model.showsSearchField = true
        field.alphaValue = 1
    }

    private func handle(key: Int, shiftHeld: Bool) -> Bool {
        if model.requiresConfirmation, let editor = panel.firstResponder as? NSTextView, editor.isFieldEditor {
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
        dismissAlias()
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
    override var canBecomeKey: Bool { childWindows?.isEmpty != false }
}
