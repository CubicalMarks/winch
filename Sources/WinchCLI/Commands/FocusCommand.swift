import CoreGraphics
import Winch

enum FocusCommand: Equatable {
    static let usage = "winch focus left|right|up|down|last"

    case direction(Direction)
    case last

    init?(arguments: ArraySlice<String>) {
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
            switch self {
            case .direction(let direction):
                focus(toward: direction, from: source, in: desktop, history: &history)
            case .last:
                failure = history.focusLast(from: source) { previous throws(WinchError) in
                    _ = try desktop.targeting(previous).focusSelection(restore: false)
                }
            }
        }
        // Commit discarded targets even when every attempt failed.
        if let failure { throw failure }
    }

    @MainActor
    private func focus(toward direction: Direction, from source: WindowIdentity?, in desktop: Desktop, history: inout WindowHistory) {
        let focused = desktop.focusedWindow
        let plan = desktop.navigationPlan(
            in: desktop.visibleWindows(forNavigation: true), toward: direction, focusedID: focused?.id, history: history)

        for candidate in plan.candidates {
            guard let window = desktop.findWindow(candidate) else { continue }
            if let focused, window.matches(focused) { continue }
            let destination = desktop.identity(for: candidate)
            guard desktop.focus(window, for: candidate.pid, visibleTarget: destination) else { continue }

            history.recordFocus(from: source, to: destination)
            history.focusStackTraversal = plan.traversal(to: candidate)
            return
        }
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
        case .last:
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
