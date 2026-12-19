import ApplicationServices

extension WindowHistory.FrameChange {
    // Check the whole entry before a desktop transfer. A failure after a partial
    // restore must never cause another change to be applied in the same command.
    func frameIsObsolete(
        from current: CGRect, displays: () -> [CGRect], access: (String) -> AccessibleWindow.WriteAccess
    ) throws(WinchError) -> Bool {
        let screens = displays()
        guard !screens.isEmpty, screens.allSatisfy({ !$0.isEmpty && !$0.isInfinite }) else {
            throw WinchError("Could not read the active displays.")
        }
        if displayIndex(for: frame, in: screens) == nil {
            guard displays() == screens else { throw WinchError("The display layout changed during undo. Try again.") }
            return true
        }

        // AXFrame can restore both components even when an individual attribute
        // is unsupported. Read-only attributes and failed queries are retryable.
        guard current != frame, access("AXFrame").status == .attributeUnsupported else { return false }
        if current.origin != frame.origin, access(kAXPositionAttribute).status == .attributeUnsupported { return true }
        if current.size != frame.size, access(kAXSizeAttribute).status == .attributeUnsupported { return true }
        return false
    }
}

extension Desktop {
    package func undoFocusedWindow() throws(WinchError) -> Int {
        guard let window = focusedWindow, let identity = focusedWindowIdentity else {
            throw WinchError("No focused window to undo changes for.")
        }
        var skipped = 0
        try withHistoryStorage { (storage) throws(WinchError) in
            skipped = try storage.undo(for: identity) { (change) throws(WinchError) in
                guard let current = window.frame else { throw WinchError("Could not read the focused window's bounds.") }
                if try change.frameIsObsolete(from: current, displays: activeDisplayBounds, access: window.writeAccess) {
                    return .obsolete
                }
                var original = current
                if let id = change.desktopID {
                    guard let spaces = Spaces() else { throw WinchError("Could not read desktops.") }
                    let outcome = try spaces.move(identity, to: .restore(id, display: change.display))
                    if outcome == .obsolete { return .obsolete }
                    guard let moved = window.frame else { throw WinchError("Could not read the window's bounds after moving it.") }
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
                return .applied
            }
        }
        return skipped
    }
}
