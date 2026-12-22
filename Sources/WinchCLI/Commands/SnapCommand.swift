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

    private static let cycleFrameTolerance: CGFloat = 16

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
                    options = options.dropFirst()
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

    private func smartStart(after last: SnapCycleProgress?, for window: WindowIdentity?, from original: CGRect?) -> Fraction? {
        guard smart, let last, let window else { return nil }
        if last.window == window {
            // Repeating a non-cycling snap keeps the split without consulting older windows.
            return settings.cycle == nil && last.command == settings && last.applied == original ? last.fraction : nil
        }
        return last.command.placement == settings.placement.opposite ? last.fraction?.complement : nil
    }

    func target(
        in bounds: CGRect, from original: CGRect?, for window: WindowIdentity?,
        history: WindowHistory, desktopID: UInt64?
    ) -> Target? {
        let recent = smart ? desktopID.flatMap { history.recentSnap(on: $0, in: bounds) } : nil
        let start = smartStart(after: recent, for: window, from: original)
        let fractions: [Fraction] =
            switch settings.cycle {
            case .all: [.half, .twoThirds, .threeQuarters, .quarter, .third]
            case .thirds: [.half, .twoThirds, .third]
            case .fourths: [.half, .threeQuarters, .quarter]
            case nil: [start ?? .half]
            }
        var targets: [Target] = []
        for fraction in fractions {
            guard let frame = frame(in: bounds, from: original ?? bounds, fraction: fraction) else { return nil }
            targets.append((frame, fraction))
        }
        guard let first = targets.first else { return nil }
        guard settings.cycle != nil, let original else { return first }
        let match = targets.first { $0.fraction == start }
        // If the pair already fits, advance rather than reapplying the same split.
        if let window, let progress = history.snapCycle(for: window), progress.command == settings,
            progress.bounds == bounds, progress.applied == original,
            let current = targets.firstIndex(where: { $0.frame == progress.requested }),
            match == nil || match?.frame == progress.requested
        {
            return targets[(current + 1) % targets.count]
        }
        if let match { return match }

        // A half-height column is not yet a full-width cycle step.
        if settings.fillsWidth && abs(original.width - first.frame.width) > Self.cycleFrameTolerance { return first }

        // Apps may round the snapped dimension to a resize increment.
        let dimension: KeyPath<CGRect, CGFloat> = isVertical ? \.height : \.width
        let anchor = cycleAnchor(of: original)
        func distance(_ index: Int) -> CGFloat {
            abs(original[keyPath: dimension] - targets[index].frame[keyPath: dimension])
        }
        let current = targets.indices.filter { index in
            let target = targets[index].frame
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
            let desktopID = settings.placement.opposite == nil ? nil : identity.flatMap { Spaces()?.desktopID(for: $0.id) }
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
            if applied != original {
                history.recordFrame(original, for: identity)
            }
            if settings.cycle != nil || desktopID != nil {
                // A step can advance even if the app left the window at its minimum size.
                history.recordSnapCycle(
                    SnapCycleProgress(
                        window: identity, command: settings, bounds: bounds, requested: target, applied: applied, fraction: fraction,
                        desktopID: desktopID
                    ))
            } else {
                history.clearSnapCycle(for: identity)
            }
        }
    }
}
