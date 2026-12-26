import CoreGraphics
import Winch

extension SnapSettings.Placement {
    fileprivate var opposite: Self? {
        switch self {
        case .left: .right
        case .right: .left
        case .up: .down
        case .down: .up
        default: nil
        }
    }
}

struct SnapCommand: Equatable {
    static let usage = """
        winch snap POSITION [-smart] [-fill] [-gap POINTS]
                            [-cycle [all|thirds|fourths]] [-smooth [MS]]
        """

    typealias Fraction = SnapSettings.Fraction
    typealias Target = (frame: CGRect, fraction: Fraction)

    let settings: SnapSettings
    private var smart = false

    private var isVertical: Bool {
        settings.placement == .up || settings.placement == .down
    }

    init?(arguments: ArraySlice<String>) {
        guard let name = arguments.first, let placement = SnapSettings.Placement(rawValue: name) else { return nil }

        var options = arguments.dropFirst()
        var cycle: SnapSettings.Cycle?
        var gap: Int?
        var fillWidth = false
        while let option = options.popFirst() {
            switch option {
            case "-cycle", "--cycle":
                guard cycle == nil, [.left, .center, .right, .up, .down].contains(placement) else { return nil }
                if let value = options.first, !value.hasPrefix("-") {
                    guard let preset = SnapSettings.Cycle(rawValue: value) else { return nil }
                    cycle = preset
                    options.removeFirst()
                } else {
                    cycle = .all
                }
            case "-smart", "--smart":
                guard !smart, placement.opposite != nil else { return nil }
                smart = true
            case "-fill":
                guard !fillWidth, placement == .up || placement == .down else { return nil }
                fillWidth = true
            case "-gap", "--gap":
                guard gap == nil, let points = options.popFirst().flatMap(Int.init), points >= 0 else {
                    return nil
                }
                gap = points
            default:
                return nil
            }
        }

        settings = SnapSettings(placement: placement, cycle: cycle, gap: gap ?? 0, fillWidth: fillWidth)
    }

    private func oppositeSnap(in history: WindowHistory, for window: WindowIdentity?, on desktopID: UInt64?, bounds: CGRect)
        -> SnapCycleProgress?
    {
        guard smart, let window, let desktopID, let opposite = settings.placement.opposite,
            let last = history.recentSnap(opposite, on: desktopID, in: bounds), last.window != window
        else { return nil }
        return last
    }

    func target(
        in bounds: CGRect, from original: CGRect?, for window: WindowIdentity?,
        history: WindowHistory, desktopID: UInt64?
    ) -> Target? {
        let opposite = oppositeSnap(in: history, for: window, on: desktopID, bounds: bounds)
        let start = opposite?.fraction.complement
        let fractions: [Fraction] =
            switch settings.cycle {
            case .all: [.half, .twoThirds, .threeQuarters, .quarter, .third]
            case .thirds: [.half, .twoThirds, .third]
            case .fourths: [.half, .threeQuarters, .quarter]
            case nil: [start ?? .half]
            }

        func nextFraction() -> Fraction {
            guard settings.cycle != nil else { return start ?? .half }
            guard let original else { return .half }
            let match = fractions.first { $0 == start }
            guard let window, let progress = history.snapCycle(for: window), progress.command == settings,
                progress.desktopID == desktopID, progress.bounds == bounds, progress.applied == original,
                let current = fractions.firstIndex(of: progress.fraction)
            else { return match ?? .half }

            if let match, match != progress.fraction,
                let theirs = opposite?.snappedAt, let ours = progress.snappedAt, theirs > ours
            {
                return match
            }
            return fractions[(current + 1) % fractions.count]
        }

        let fraction = nextFraction()
        // Reject a gap that would leave any step in the cycle unusable.
        var target: Target?
        for step in fractions {
            guard let frame = frame(in: bounds, from: original ?? bounds, fraction: step) else { return nil }
            if step == fraction { target = (frame, step) }
        }
        return target
    }

    private func frame(in bounds: CGRect, from original: CGRect, fraction: Fraction) -> CGRect? {
        let (minY, maxY) =
            switch settings.placement {
            case .up, .topLeft, .topRight: (bounds.minY, bounds.minY + fraction.points(in: bounds.height))
            case .down, .bottomLeft, .bottomRight: (bounds.minY + fraction.points(in: bounds.height, complemented: true), bounds.maxY)
            default: (bounds.minY, bounds.maxY)
            }

        // Two tiles share an interior gap. The top display edge stays flush.
        let margin = CGFloat(settings.gap)
        let y = minY + (minY == bounds.minY ? 0 : margin / 2)
        let bottom = maxY - (maxY == bounds.maxY ? margin : margin / 2)
        guard bottom > y else { return nil }

        let (minX, maxX): (CGFloat, CGFloat)
        switch settings.placement {
        case .left, .topLeft, .bottomLeft:
            (minX, maxX) = (bounds.minX, bounds.minX + fraction.points(in: bounds.width))
        case .center:
            let radius = fraction.points(in: bounds.width) / 2
            (minX, maxX) = (bounds.midX - radius, bounds.midX + radius)
        case .right, .topRight, .bottomRight:
            (minX, maxX) = (bounds.minX + fraction.points(in: bounds.width, complemented: true), bounds.maxX)
        case .up, .down, .fill:
            if isVertical && !settings.fillsWidth {
                // Preserve the column, including any gap already applied by a horizontal snap.
                return CGRect(x: original.minX, y: y, width: original.width, height: bottom - y)
            }
            (minX, maxX) = (bounds.minX, bounds.maxX)
        }
        let x = minX + (minX == bounds.minX ? margin : margin / 2)
        let right = maxX - (maxX == bounds.maxX ? margin : margin / 2)
        guard right > x else { return nil }
        return CGRect(x: x, y: y, width: right - x, height: bottom - y)
    }

    @MainActor
    func run(in desktop: Desktop) throws(WinchError) {
        try desktop.withTargetWindow(
            missingWindow: "No focused window to snap."
        ) { (window, original, bounds, identity, history) throws(WinchError) in
            guard let bounds else { throw WinchError("Could not find a display for the window.") }
            let tracksSnap = settings.cycle != nil || settings.placement.opposite != nil
            let desktopID = tracksSnap ? identity.flatMap { Spaces()?.desktopID(for: $0.id) } : nil
            guard
                let (target, fraction) = target(
                    in: bounds, from: original, for: identity, history: history, desktopID: desktopID)
            else {
                throw WinchError("The gap leaves no room for one or more snap regions on this display.")
            }
            guard desktop.applyFrame(target, from: original, to: window) else {
                throw WinchError("The window could not be snapped.")
            }
            guard let identity else { return }

            let timeout =
                settings.placement == .fill ? WindowFrameConfirmation.animatedTimeout : WindowFrameConfirmation.standardTimeout
            let applied = target == original ? original : window.frameAfterUpdate(from: original, timeout: timeout)
            guard let applied else { return }
            if settings.cycle != nil || desktopID != nil {
                // A step can advance even if the app left the window at its minimum size.
                history.recordSnapCycle(
                    SnapCycleProgress(
                        window: identity, command: settings, bounds: bounds, fraction: fraction, applied: applied,
                        desktopID: desktopID
                    ), from: original)
            } else if applied != original {
                history.recordFrame(original, for: identity)
            } else {
                history.clearSnapCycle(for: identity)
            }
        }
    }
}
