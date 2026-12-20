import CoreGraphics

extension WindowHistory.FrameChange {
    // Check both write paths before moving the window to another desktop.
    func checkFrame(
        from current: CGRect, displays: [CGRect], canSetFrame: @autoclosure () -> Bool,
        canMove: @autoclosure () -> Bool, canResize: @autoclosure () -> Bool
    ) throws(WinchError) {
        guard displayIndex(for: frame, in: displays) != nil else {
            throw WinchError("The saved frame is outside the active displays.")
        }
        guard current != frame, !canSetFrame() else { return }
        guard current.origin == frame.origin || canMove(), current.size == frame.size || canResize() else {
            throw WinchError("The focused window cannot be moved or resized as required.")
        }
    }
}

extension SharedWindowHistory {
    func undo(
        for identity: WindowIdentity, isFocused: () -> Bool,
        restore: (WindowHistory.FrameChange) throws(WinchError) -> Void
    ) throws(WinchError) {
        var failure: WinchError?
        try update { (history) throws(WinchError) in
            guard let change = history.popChange(for: identity) else {
                throw WinchError("No Winch changes to undo for the focused window.")
            }

            // Lock and focus errors abort the transaction. Only a failed restore
            // commits the cleared history before reporting the original error.
            func attempt() throws(WinchError) {
                guard isFocused() else { throw WinchError("The focused window changed before undo.") }
                do throws(WinchError) {
                    try restore(change)
                } catch {
                    // Focus can change while the snapshot is being prepared, before any move.
                    if case .focusChangedBeforeMove = error { throw error }
                    failure = error
                }
            }

            if change.desktopID != nil {
                try Spaces.withTransitionLock(attempt)
            } else {
                try attempt()
            }
            if failure != nil { history.clearUndo(for: identity) }
        }
        if let failure { throw WinchError("\(failure.message) Undo history cleared for this window.") }
    }
}

extension Desktop {
    package func undoFocusedWindow() throws(WinchError) {
        guard let window = focusedWindow, let identity = focusedWindowIdentity else {
            throw WinchError("No focused window to undo changes for.")
        }
        try Self.withHistoryStorage { (storage) throws(WinchError) in
            try storage.undo(
                for: identity, isFocused: { Desktop()?.focusedWindowIdentity == identity },
                restore: { (change) throws(WinchError) in
                    guard let current = window.frame else { throw WinchError("Could not read the focused window’s bounds.") }
                    try change.checkFrame(
                        from: current, displays: activeDisplayBounds(), canSetFrame: window.canSetFrame(from: current),
                        canMove: window.canMove, canResize: window.canResize)
                    var original = current
                    if let id = change.desktopID {
                        guard let spaces = Spaces() else { throw WinchError("Could not read desktops.") }
                        try spaces.moveLocked(identity, in: self, to: .restore(id))
                        guard let moved = window.frame else { throw WinchError("Could not read the window’s bounds after moving it.") }
                        original = moved
                    }
                    guard applyFrame(change.frame, from: original, to: window),
                        confirmAccessibilityChange(
                            timeout: WindowFrameConfirmation.animatedTimeout,
                            {
                                guard let applied = window.frame else { return false }
                                return framesMatch(applied, change.frame)
                            })
                    else { throw WinchError("The focused window could not be restored.") }
                })
        }
    }
}
