import Winch

struct UndoCommand: Equatable {
    static let usage = "winch undo"

    init?(arguments: ArraySlice<String>) {
        guard arguments.isEmpty else { return nil }
    }

    @MainActor
    func run(in desktop: Desktop) throws(WinchError) {
        guard let window = desktop.focusedWindow else {
            throw WinchError("No focused window to undo changes for.")
        }

        try desktop.withWindowHistory { (history) throws(WinchError) in
            guard let identity = desktop.focusedWindowIdentity, let target = history.previousFrame(for: identity) else {
                throw WinchError("No Winch changes to undo for the focused window.")
            }
            if let id = history.previousDesktop(for: identity) {
                try desktop.restoreDesktop(id, for: identity)
            }
            guard let original = window.frame else {
                throw WinchError("Could not read the focused window's bounds.")
            }
            guard desktop.applyFrame(target, from: original, to: window),
                confirmAccessibilityChange(
                    timeout: WindowFrameConfirmation.animatedTimeout,
                    {
                        guard let applied = window.frame else { return false }
                        return framesMatch(applied, target)
                    })
            else {
                throw WinchError("The focused window could not be restored.")
            }
            history.discardPreviousFrame(for: identity)
        }
    }
}
