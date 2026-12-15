import CoreGraphics

enum FocusCommand: Equatable {
    static let usage = "winch focus left|right|up|down|last"

    case direction(Direction)
    case last

    init?(arguments: ArraySlice<String>) {
        guard arguments.count == 1, let value = arguments.first else { return nil }
        if value == "last" {
            self = .last
        } else if let direction = Direction(rawValue: value) {
            self = .direction(direction)
        } else {
            return nil
        }
    }

    @MainActor
    func run(in desktop: Desktop) throws(WinchError) {
        try desktop.withWindowHistory { (history) throws(WinchError) in
            let source = desktop.focusedWindowIdentity
            switch self {
            case .direction(let direction):
                if focus(toward: direction, in: desktop, history: &history) {
                    history.previousFocus = source
                }
            case .last:
                guard let previous = history.previousFocus, previous != source,
                      let candidate = desktop.visibleWindow(matching: previous),
                      let window = desktop.findWindow(candidate)
                else {
                    throw WinchError("No previous Winch-focused window is available.")
                }

                guard desktop.focus(window, for: candidate) else {
                    throw WinchError("The previous window could not be focused.")
                }
                history.previousFocus = source
                history.focusStackTraversal = nil
            }
        }
    }

    @MainActor
    private func focus(toward direction: Direction, in desktop: Desktop, history: inout WindowHistory) -> Bool {
        let focused = desktop.focusedWindow
        let focusedID = focused?.id
        let sourceFrame = focused?.frame ?? CGRect(origin: desktop.pointerLocation, size: .zero)
        let windows = desktop.visibleWindows()
        let traversal = history.focusStackTraversal
        let entryID = traversal?.direction == direction && traversal?.focusedID == focusedID ? traversal?.entryID : nil
        let candidates = rankedCandidates(
            in: windows,
            from: sourceFrame,
            toward: direction,
            focusedWindowID: focusedID,
            displays: desktop.activeDisplayBounds(),
            stackEntryID: entryID
        )

        for candidate in candidates {
            guard let window = desktop.findWindow(candidate) else { continue }
            if let focused, window.matches(focused) { continue }
            guard desktop.focus(window, for: candidate) else { return false }

            let previousFrame = windows.first { $0.id == focusedID }?.frame ?? sourceFrame
            let stackEntry = windowsShareStack(previousFrame, candidate.frame) ? entryID : candidate.id
            history.focusStackTraversal = stackEntry.map {
                WindowHistory.FocusStackTraversal(direction: direction, entryID: $0, focusedID: candidate.id)
            }
            return true
        }
        return false
    }
}
