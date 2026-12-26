import Combine
import CoreGraphics
import Foundation
import Winch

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

enum PickerMode {
    case held, explicit, search, alias
}

@MainActor
final class PickerModel: ObservableObject {
    private(set) var candidates: [SwitchCandidate]
    private let byApplication: Bool
    private var siblings: [SwitchCandidate]
    private var removals: [SwitchAction] = []
    private var restored: Set<WindowIdentity> = []
    private(set) var fullLayout: SwitchPanelLayout
    private var searchFields: [[WindowSearchField]] = []
    private(set) var aliases: [WindowIdentity: [String]] = [:]
    private(set) var displayedIndices: [Int]
    private(set) var layout: SwitchPanelLayout
    @Published var mode: PickerMode
    private var deferredWindows: [SwitchCandidate] = []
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
        guard change.action.includes(candidate.identity) else { return false }
        return !change.confirmed || candidate.hiddenOrMinimized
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

    func aliasEditorFrame(size: CGSize) -> CGRect {
        fullLayout.aliasEditorFrame(size: size, selected: selected, scrollOffset: viewport?.lowerBound ?? 0)
    }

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
        if action.includes(candidates[selected].identity) { visibilityChange = (action, confirmed) }
        // A timed-out request may still take effect. Don't undo it on release.
        guard confirmed else { return }
        objectWillChange.send()
        switch action {
        case .minimize(let id, let minimized):
            guard let index = candidates.firstIndex(where: { $0.identity == id }) else { return }
            candidates[index].minimized = minimized
            if !minimized { restored.insert(id) }
        case .hide(let pid, let hidden):
            for i in candidates.indices where candidates[i].identity.pid == pid { candidates[i].hidden = hidden }
            for i in siblings.indices where siblings[i].identity.pid == pid { siblings[i].hidden = hidden }
        default: return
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
        style: SwitchStyle = .thumbnails, mode: PickerMode = .explicit, byApplication: Bool = false
    ) {
        self.byApplication = byApplication
        let (candidates, siblings) = Self.group(windows, byApplication: byApplication)
        self.siblings = siblings
        self.candidates = candidates
        self.selected = candidates.indices.contains(selected) ? selected : 0
        self.mode = mode
        let layout = SwitchPanelLayout(area: area, windows: candidates.map(\.size), thumbnailWidth: thumbnailWidth, style: style)
        self.layout = layout
        fullLayout = layout
        displayedIndices = Array(candidates.indices)
    }

    func finishAlias() -> Bool {
        mode = .explicit
        defer { deferredWindows.removeAll() }
        return !deferredWindows.isEmpty && appendRecovered(deferredWindows)
    }

    func appendRecovered(_ windows: [SwitchCandidate]) -> Bool {
        // A reflow would move the selected card under the editor.
        if mode == .alias {
            deferredWindows += windows
            return false
        }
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
            reflow()
            return true
        }
        siblings.removeAll { removal.includes($0.identity) }
        let remaining = candidates.indices.filter { !removal.includes(candidates[$0].identity) }
        guard let last = remaining.indices.last else { return false }
        removals.append(removal)
        let next = remaining.firstIndex { $0 >= selected } ?? last
        candidates = remaining.map { candidates[$0] }
        selected = next
        reflow()
        return true
    }

    func loadAliases(read: @MainActor () throws(WinchError) -> [String: WindowIdentity] = Desktop.aliases) async {
        // A resize or Zen transition may still hold the lock when the picker opens.
        for delay in [0, 50, 100, 200] {
            if delay > 0 {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            }
            do {
                updateAliases(try read())
                return
            } catch .windowLockBusy {
                continue
            } catch {
                return
            }
        }
    }

    func updateAliases(_ names: [String: WindowIdentity]) {
        objectWillChange.send()
        aliases = Dictionary(grouping: names, by: \.value).mapValues { $0.map(\.key).sorted() }
        searchFields.removeAll()
        filterCandidates(keepSelection: true)
        notifyViewportChanged()
    }

    private func reflow() {
        searchFields.removeAll()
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

        if searchFields.isEmpty {
            searchFields = candidates.map { candidate in
                ([candidate.title, candidate.applicationName] + (aliases[candidate.identity] ?? [])).map(WindowSearchField.init)
            }
        }
        let phrase = terms.joined(separator: " ")
        let matches = searchFields.enumerated().compactMap { index, fields -> (index: Int, phraseCost: Int, termCost: Int)? in
            if fields.contains(where: { $0.text == phrase }) { return (index, 0, 0) }
            var termCost = 0
            for term in terms {
                let costs = fields.compactMap { $0.matchCost(for: term) }
                guard let cost = costs.min() else { return nil }
                termCost += cost
            }
            let phraseCost = fields.contains { $0.containsPhrase(terms) } ? 1 : 2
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
