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
        } else if let direction = Direction(rawValue: value) {
            self = .direction(direction)
        } else {
            return nil
        }
    }

    @MainActor
    func run(in desktop: Desktop) throws(WinchError) {
        try Desktop.withWindowHistory { (history) throws(WinchError) in
            let source = desktop.focusedWindowIdentity
            switch self {
            case .direction(let direction):
                focus(toward: direction, from: source, in: desktop, history: &history)
            case .last:
                guard let previous = history.previousFocus, previous != source,
                    let candidate = desktop.visibleWindow(matching: previous),
                    let window = desktop.findWindow(candidate)
                else {
                    throw WinchError("No previous Winch-focused window is available.")
                }

                guard desktop.focus(window, for: candidate.pid, timeout: Desktop.directFocusTimeout, visibleTarget: previous) else {
                    throw WinchError("The previous window could not be focused.")
                }
                history.recordFocus(from: source, to: previous)
            }
        }
    }

    @MainActor
    private func focus(toward direction: Direction, from source: WindowIdentity?, in desktop: Desktop, history: inout WindowHistory) {
        let focused = desktop.focusedWindow
        let focusedID = focused?.id
        let pointerFrame = CGRect(origin: desktop.pointerLocation ?? .zero, size: .zero)
        let windows = desktop.visibleWindows(forNavigation: true)
        let storedTraversal = history.focusStackTraversal
        let traversal =
            storedTraversal?.direction == direction && storedTraversal?.focusedID == focusedID
            ? storedTraversal : nil
        let candidates = rankedCandidates(
            in: windows,
            from: pointerFrame,
            toward: direction,
            focusedWindowID: focusedID,
            displays: desktop.activeDisplayBounds(),
            traversal: traversal
        )

        for candidate in candidates {
            guard let window = desktop.findWindow(candidate) else { continue }
            if let focused, window.matches(focused) { continue }
            let destination = desktop.identity(for: candidate)
            guard desktop.focus(window, for: candidate.pid, visibleTarget: destination) else { continue }

            if let destination {
                history.recordFocus(from: source, to: destination)
            } else {
                history.previousFocus = source
            }
            history.focusStackTraversal = nextStackTraversal(
                toward: direction, from: focusedID, to: candidate, in: windows, continuing: traversal
            )
            return
        }
    }
}
