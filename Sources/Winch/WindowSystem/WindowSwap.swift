import AppKit

extension WindowIdentity {
    package func isVisible(in windows: [Window]) -> Bool {
        windows.contains { $0.id == id && $0.pid == pid }
    }
}

struct SwapFrame {
    let original: CGRect
    let target: CGRect

    init(from original: CGRect, to destination: CGRect, resizable: Bool = true) {
        self.original = original
        target = CGRect(origin: destination.origin, size: resizable ? destination.size : original.size)
    }

    // Apps can quantize sizes. A resize alone is not a successful move.
    func accepts(_ applied: CGRect) -> Bool {
        if applied == original { return original == target }
        return framesMatch(applied, CGRect(origin: target.origin, size: applied.size))
    }
}

@MainActor
struct SwapMove {
    private var desktop: Desktop
    private let exact: Bool
    let window: AccessibleWindow
    private let frame: SwapFrame

    init?(_ desktop: Desktop, from original: CGRect, to target: CGRect, exact: Bool = false) {
        guard let window = desktop.targetWindow else { return nil }
        let direct = window.canSetFrame(from: original)
        guard direct || original.origin == target.origin || window.canMove else { return nil }
        let resizable = original.size == target.size || direct || window.canResize
        guard !exact || resizable else { return nil }
        self.exact = exact
        self.desktop = desktop
        self.desktop.motion = .instant
        self.window = window
        frame = SwapFrame(from: original, to: target, resizable: resizable)
    }

    // A window can disappear from the screen while resolving Accessibility elements.
    func canSwap(with other: SwapMove, source: WindowIdentity, partner: WindowIdentity) -> Bool {
        guard !desktop.targetApplication.isHidden, !other.desktop.targetApplication.isHidden,
            !window.isMinimized, !other.window.isMinimized
        else { return false }
        let visible = desktop.visibleWindows()
        return source.isVisible(in: visible) && partner.isVisible(in: visible)
    }

    private func accepts(_ applied: CGRect) -> Bool {
        exact ? framesMatch(applied, frame.target) : frame.accepts(applied)
    }

    private func restore() {
        guard let current = window.frame else { return }
        _ = desktop.applyFrame(frame.original, from: current, to: window)
    }

    // Both windows follow one clock, even when one application answers slowly.
    func perform(with other: SwapMove, motion: WindowMotion) -> (CGRect, CGRect)? {
        var a = frame.original
        var b = other.frame.original
        func write(_ first: CGRect, _ second: CGRect) -> Bool {
            guard desktop.applyFrame(first, from: a, to: window),
                other.desktop.applyFrame(second, from: b, to: other.window)
            else { return false }
            a = first
            b = second
            return true
        }
        motion.animate(from: frame.original) { progress in
            let first = WindowMotion.interpolate(frame.original, frame.target, progress)
            let second = WindowMotion.interpolate(other.frame.original, other.frame.target, progress)
            if first == frame.target && second == other.frame.target { return false }
            return write(first, second)
        }
        if write(frame.target, other.frame.target) {
            var result: (CGRect, CGRect)?
            _ = confirmAccessibilityChange(timeout: WindowFrameConfirmation.animatedTimeout) {
                guard let first = window.frame, let second = other.window.frame else { return false }
                guard accepts(first), other.accepts(second) else { return false }
                result = (first, second)
                return true
            }
            if let result { return result }
        }
        restore()
        other.restore()
        return nil
    }
}

extension Desktop {
    package func swapFocusedWindow<C: Sequence<WindowIdentity>>(
        forNavigation: Bool = true, candidates: (WindowIdentity, WindowHistory, [Window]) -> C
    ) throws(WinchError) {
        var failed = false
        try withWindowFrame(missingWindow: "No focused window to swap.") { (_, original, identity, history) throws(WinchError) in
            guard let identity else { throw WinchError("Could not identify the focused window.") }
            let windows = visibleWindows(forNavigation: forNavigation)
            guard identity.isVisible(in: windows) else { return }
            for id in candidates(identity, history, windows) {
                guard id != identity, let other = try? targeting(id), let window = other.targetWindow
                else { continue }
                guard let destination = window.frame else { throw WinchError.inaccessibleTarget }
                guard original != destination else { return }
                guard let a = SwapMove(self, from: original, to: destination),
                    let b = SwapMove(other, from: destination, to: original)
                else { throw WinchError("The windows cannot be swapped.") }
                guard a.canSwap(with: b, source: identity, partner: id) else { continue }
                guard targetIsCurrent(identity), other.targetIsCurrent(id) else { throw WinchError.inaccessibleTarget }
                if let (first, second) = a.perform(with: b, motion: motion) {
                    if targetIsCurrent(identity) { a.window.raise() }
                    history.recordSwap(identity, from: original, to: first, id, from: destination, to: second)
                } else {
                    // Preserve undo for any change that survived rollback.
                    if let frame = a.window.frame, frame != original { history.recordFrame(original, for: identity) }
                    if let frame = window.frame, frame != destination { history.recordFrame(destination, for: id) }
                    failed = true
                }
                return
            }
        }
        if failed { throw WinchError("Could not confirm the window swap.") }
    }
}
