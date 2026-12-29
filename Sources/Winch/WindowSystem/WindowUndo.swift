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
            throw WinchError("The window cannot be moved or resized as required.")
        }
    }
}

extension SharedWindowHistory {
    @discardableResult
    func undo(
        for identity: WindowIdentity, undone: Set<WindowIdentity> = [], isCurrent: () -> Bool,
        restorePair: (WindowHistory.FrameChange, WindowHistory.FrameChange) -> Bool = { _, _ in false },
        restore: (WindowHistory.FrameChange) throws(WinchError) -> Void
    ) throws(WinchError) -> Set<WindowIdentity> {
        // A pipe can name both halves of a swap. Undo each window at most once.
        guard !undone.contains(identity) else { return undone }
        var restored = undone
        restored.insert(identity)
        var failure: WinchError?
        try update { (history) throws(WinchError) in
            guard let change = history.popChange(for: identity) else {
                throw WinchError("No Winch changes to undo for the window.")
            }

            // Lock and focus errors abort the transaction. Only a failed restore
            // commits the cleared history before reporting the original error.
            func attempt() throws(WinchError) {
                guard isCurrent() else { throw WinchError("The window changed before undo.") }
                do throws(WinchError) {
                    if let partner = history.partner(of: change), !undone.contains(partner.window), restorePair(change, partner) {
                        _ = history.popChange(for: partner.window)
                        restored.insert(partner.window)
                    } else {
                        try restore(change)
                    }
                } catch {
                    // Focus can change while the snapshot is being prepared, before any move.
                    if case .inaccessibleTarget = error { throw error }
                    if case .desktopMoveBlocked = error { throw error }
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
        return restored
    }
}

extension Desktop {
    private func restoreSwap(_ change: WindowHistory.FrameChange, _ partner: WindowHistory.FrameChange) -> Bool {
        guard let applied = change.applied, let partnerApplied = partner.applied,
            let current = targetWindow?.frame, framesMatch(current, applied),
            let other = try? targeting(partner.window), let window = other.targetWindow,
            let second = window.frame, framesMatch(second, partnerApplied)
        else { return false }
        let displays = activeDisplayBounds()
        guard displayIndex(for: change.frame, in: displays) != nil,
            displayIndex(for: partner.frame, in: displays) != nil,
            let a = SwapMove(self, from: current, to: change.frame, exact: true),
            let b = SwapMove(other, from: second, to: partner.frame, exact: true),
            a.canSwap(with: b, source: change.window, partner: partner.window)
        else { return false }
        return a.perform(with: b, motion: motion) != nil
    }

    package func undoTargetWindow(undone: inout Set<WindowIdentity>) throws(WinchError) {
        guard let identity = targetIdentity else {
            throw WinchError("No focused window to undo changes for.")
        }
        try Self.withHistoryStorage(waitForLock: motion.lockWait) { (storage) throws(WinchError) in
            undone = try storage.undo(
                for: identity, undone: undone, isCurrent: { targetIsCurrent(identity) },
                restorePair: restoreSwap,
                restore: { (change) throws(WinchError) in
                    // AX can omit windows after a transfer. A desktop-only undo is safe
                    // without an AX element when the frame already matches.
                    guard let window = targetWindow else {
                        guard let id = change.desktopID, let current = serverWindow(identity)?.frame,
                            framesMatch(current, change.frame), let spaces = Spaces()
                        else { throw WinchError.inaccessibleTarget }
                        try spaces.moveLocked(identity, in: self, to: .restore(id))
                        guard let applied = serverWindow(identity)?.frame, framesMatch(applied, change.frame) else {
                            throw WinchError("Could not confirm the restored window frame.")
                        }
                        return
                    }
                    guard let current = window.frame else { throw WinchError("Could not read the window’s bounds.") }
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
                    else { throw WinchError("The window could not be restored.") }
                })
        }
    }
}
