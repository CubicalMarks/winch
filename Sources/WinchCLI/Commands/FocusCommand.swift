import CoreGraphics
import Winch

enum FocusCommand: Equatable {
    static let usage = "winch focus left|right|up|down\n       winch focus last [-visible]"

    case direction(Direction)
    case last
    case lastVisible

    init?(arguments: ArraySlice<String>) {
        if arguments.elementsEqual(["last", "-visible"]) {
            self = .lastVisible
            return
        }
        guard arguments.count == 1, let value = arguments.first else { return nil }
        if value == "last" {
            self = .last
            return
        }
        guard let direction = Direction(rawValue: value) else { return nil }
        self = .direction(direction)
    }

    @MainActor
    func run(in desktop: Desktop) throws(WinchError) {
        var failure: WinchError?
        try Desktop.withWindowHistory { (history) throws(WinchError) in
            let source = desktop.focusedWindowIdentity
            lazy var windows = desktop.visibleWindows(forNavigation: true)
            let plan: FocusPlan?
            switch self {
            case .direction(let direction):
                plan = desktop.navigationPlan(
                    in: windows, toward: direction, focusedID: desktop.focusedWindow?.id, history: history)
            case .last, .lastVisible:
                let visibleOnly = self == .lastVisible
                failure = history.focusLast(from: source, visible: visibleOnly ? desktop.visibleWindows() : nil) {
                    previous throws(WinchError) in
                    _ = try desktop.targeting(previous).focusSelection(restore: false, visibleOnly: visibleOnly)
                }
                guard source == nil, failure == .noPreviousWindow else { return }
                plan = nil
            }

            let candidates =
                plan?.candidates
                ?? frontmostCandidates(
                    in: windows,
                    from: CGRect(origin: desktop.pointerLocation ?? .zero, size: .zero), displays: desktop.activeDisplayBounds())
            for candidate in candidates {
                guard let window = desktop.findWindow(candidate) else { continue }
                if let focused = desktop.focusedWindow, window.matches(focused) { continue }
                let destination = desktop.identity(for: candidate)
                guard desktop.focus(window, for: candidate.pid, visibleTarget: destination) else { continue }

                history.recordFocus(from: source, to: destination)
                history.focusStackTraversal = plan?.traversal(to: candidate)
                failure = nil
                return
            }
        }
        // Commit discarded targets even when every attempt failed.
        if let failure { throw failure }
    }
}

extension Desktop {
    fileprivate func navigationPlan(in windows: [Window], toward direction: Direction, focusedID: CGWindowID?, history: WindowHistory)
        -> FocusPlan
    {
        focusPlan(
            in: windows,
            from: CGRect(origin: pointerLocation ?? .zero, size: .zero),
            toward: direction, focusedWindowID: focusedID,
            displays: activeDisplayBounds(), traversal: history.focusStackTraversal)
    }

    func swap(with target: FocusCommand) throws(WinchError) {
        switch target {
        case .direction(let direction):
            try swapFocusedWindow { source, history, windows in
                let plan = navigationPlan(in: windows, toward: direction, focusedID: source.id, history: history)
                return plan.candidates.lazy.compactMap(identity(for:))
            }
        case .last, .lastVisible:
            try swapFocusedWindow(forNavigation: false) { source, history, windows in
                history.previousWindows(from: source, visible: windows)
            }
        }
    }
}

extension WindowHistory {
    func previousWindows(from source: WindowIdentity, visible: [Window]) -> [WindowIdentity] {
        recentWindows.filter { $0 != source && $0.isVisible(in: visible) }
    }
}
