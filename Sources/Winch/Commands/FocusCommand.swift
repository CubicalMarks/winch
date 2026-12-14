import CoreGraphics

struct FocusCommand: Equatable {
    static let usage = "winch focus left|right|up|down"

    let direction: Direction

    @MainActor
    func run(in desktop: Desktop) {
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

            desktop.focus(window, for: candidate)
            return
        }
    }
}

extension FocusCommand {
    init?(arguments: ArraySlice<String>) {
        guard arguments.count == 1, let value = arguments.first,
              let direction = Direction(rawValue: value)
        else { return nil }

        self.init(direction: direction)
    }
}
