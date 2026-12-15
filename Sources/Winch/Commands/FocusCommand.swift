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
                if focus(toward: direction, in: desktop) {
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
            }
        }
    }

    @MainActor
    private func focus(toward direction: Direction, in desktop: Desktop) -> Bool {
        let focused = desktop.focusedWindow
        let sourceFrame = focused?.frame ?? CGRect(origin: desktop.pointerLocation, size: .zero)
        let candidates = rankedCandidates(
            in: desktop.visibleWindows(),
            from: sourceFrame,
            toward: direction,
            focusedWindowID: focused?.id,
            displays: desktop.activeDisplayBounds()
        )

        for candidate in candidates {
            guard let window = desktop.findWindow(candidate) else { continue }
            if let focused, window.matches(focused) { continue }
            return desktop.focus(window, for: candidate)
        }
        return false
    }
}
