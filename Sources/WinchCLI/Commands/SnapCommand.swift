import CoreGraphics
import Winch

struct SnapCommand: Equatable {
    static let usage = """
        winch snap POSITION [-fill] [-gap POINTS]
                            [-cycle [all|thirds|fourths]] [-smooth [MS]]
        """

    private static let cycleFrameTolerance: CGFloat = 16

    private enum Fraction: Int {
        // Twelfths give the complementary fractions a common split coordinate.
        case quarter = 3
        case third = 4
        case half = 6
        case twoThirds = 8
        case threeQuarters = 9

        private static let unitsPerWhole = 12

        func points(in length: CGFloat, complemented: Bool = false) -> CGFloat {
            let units = complemented ? Self.unitsPerWhole - rawValue : rawValue
            return (length * CGFloat(units) / CGFloat(Self.unitsPerWhole)).rounded(.down)
        }
    }

    let settings: SnapSettings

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
                    options = options.dropFirst()
                } else {
                    cycle = .all
                }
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

    func frame(
        in bounds: CGRect, from original: CGRect? = nil,
        for window: WindowIdentity? = nil, continuing progress: SnapCycleProgress? = nil
    ) -> CGRect? {
        let fractions: [Fraction] =
            switch settings.cycle {
            case .all where isVertical: [.half, .twoThirds, .threeQuarters, .quarter, .third]
            case .all: [.third, .half, .twoThirds, .threeQuarters, .quarter]
            case .thirds: [.half, .twoThirds, .third]
            case .fourths: [.half, .threeQuarters, .quarter]
            case nil: [.half]
            }
        let targets = fractions.compactMap { frame(in: bounds, from: original ?? bounds, fraction: $0) }
        guard targets.count == fractions.count, let first = targets.first else { return nil }
        guard settings.cycle != nil, let original else { return first }
        if let progress, progress.window == window, progress.command == settings,
            progress.bounds == bounds, progress.applied == original,
            let current = targets.firstIndex(of: progress.requested)
        {
            return targets[(current + 1) % targets.count]
        }

        // A half-height column is not yet a full-width cycle step.
        if settings.fillsWidth && abs(original.width - first.width) > Self.cycleFrameTolerance { return first }

        // Apps may round the snapped dimension to a resize increment.
        let dimension: KeyPath<CGRect, CGFloat> = isVertical ? \.height : \.width
        let anchor = cycleAnchor(of: original)
        func distance(_ index: Int) -> CGFloat {
            abs(original[keyPath: dimension] - targets[index][keyPath: dimension])
        }
        let current = targets.indices.filter { index in
            let target = targets[index]
            return abs(anchor - cycleAnchor(of: target)) <= Self.cycleFrameTolerance
                && distance(index) <= Self.cycleFrameTolerance
        }.min { first, second in
            distance(first) < distance(second)
        }
        guard let current else { return first }
        return targets[(current + 1) % targets.count]
    }

    private func cycleAnchor(of frame: CGRect) -> CGFloat {
        switch settings.placement {
        case .up: frame.minY
        case .down: frame.maxY
        case .right: frame.maxX
        case .center: frame.midX
        default: frame.minX
        }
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
            guard let target = frame(in: bounds, from: original, for: identity, continuing: identity.flatMap { history.snapCycle(for: $0) })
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
            if applied != original {
                history.recordFrame(original, for: identity)
            }
            if settings.cycle != nil {
                // A step can advance even if the app left the window at its minimum size.
                history.recordSnapCycle(
                    SnapCycleProgress(
                        window: identity, command: settings, bounds: bounds, requested: target, applied: applied
                    ))
            } else {
                history.clearSnapCycle(for: identity)
            }
        }
    }
}
