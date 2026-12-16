import CoreGraphics
import Winch

struct SnapCommand: Equatable {
    static let usage =
        "winch snap left|center|right|topLeft|topRight|bottomLeft|bottomRight|fill"
        + " [-cycle [all|thirds|fourths]] [-gap POINTS]"

    private static let cycleFrameTolerance: CGFloat = 16

    private enum Width: Int {
        // Twelfths give the complementary fractions a common split coordinate.
        case quarter = 3
        case third = 4
        case half = 6
        case twoThirds = 8
        case threeQuarters = 9

        private static let unitsPerWidth = 12

        func points(in width: CGFloat, complemented: Bool = false) -> CGFloat {
            let units = complemented ? Self.unitsPerWidth - rawValue : rawValue
            return (width * CGFloat(units) / CGFloat(Self.unitsPerWidth)).rounded(.down)
        }
    }

    let settings: SnapSettings

    init?(arguments: ArraySlice<String>) {
        guard let name = arguments.first, let placement = SnapSettings.Placement(rawValue: name) else { return nil }

        var options = arguments.dropFirst()
        var cycle: SnapSettings.Cycle?
        var gap: Int?
        while let option = options.popFirst() {
            switch option {
            case "-cycle", "--cycle":
                guard cycle == nil, [.left, .center, .right].contains(placement) else { return nil }
                if let value = options.first, !value.hasPrefix("-") {
                    guard let preset = SnapSettings.Cycle(rawValue: value) else { return nil }
                    cycle = preset
                    options = options.dropFirst()
                } else {
                    cycle = .all
                }
            case "-gap", "--gap":
                guard gap == nil, let points = options.popFirst().flatMap(Int.init), points >= 0 else {
                    return nil
                }
                gap = points
            default:
                return nil
            }
        }

        settings = SnapSettings(placement: placement, cycle: cycle, gap: gap ?? 0)
    }

    func frame(
        in bounds: CGRect, from original: CGRect? = nil,
        for window: WindowIdentity? = nil, continuing progress: SnapCycleProgress? = nil
    ) -> CGRect? {
        let widths: [Width] =
            switch settings.cycle {
            case .all: [.half, .twoThirds, .threeQuarters, .quarter, .third]
            case .thirds: [.half, .twoThirds, .third]
            case .fourths: [.half, .threeQuarters, .quarter]
            case nil: [.half]
            }
        let targets = widths.compactMap { frame(in: bounds, width: $0) }
        guard targets.count == widths.count, let first = targets.first else { return nil }
        guard settings.cycle != nil, let original else { return first }
        if let progress, progress.window == window, progress.command == settings,
            progress.bounds == bounds, progress.applied == original,
            let current = targets.firstIndex(of: progress.requested)
        {
            return targets[(current + 1) % targets.count]
        }

        // Apps may constrain the height or round their horizontal size to a resize increment.
        let anchor = horizontalAnchor(of: original)
        let current = targets.indices.filter { index in
            let target = targets[index]
            return abs(anchor - horizontalAnchor(of: target)) <= Self.cycleFrameTolerance
                && abs(original.width - target.width) <= Self.cycleFrameTolerance
        }.min { first, second in
            abs(original.width - targets[first].width) < abs(original.width - targets[second].width)
        }
        guard let current else { return first }
        return targets[(current + 1) % targets.count]
    }

    private func horizontalAnchor(of frame: CGRect) -> CGFloat {
        switch settings.placement {
        case .right: frame.maxX
        case .center: frame.midX
        default: frame.minX
        }
    }

    private func frame(in bounds: CGRect, width: Width) -> CGRect? {
        let (minX, maxX): (CGFloat, CGFloat)
        switch settings.placement {
        case .left, .topLeft, .bottomLeft:
            (minX, maxX) = (bounds.minX, bounds.minX + width.points(in: bounds.width))
        case .center:
            let radius = width.points(in: bounds.width) / 2
            (minX, maxX) = (bounds.midX - radius, bounds.midX + radius)
        case .right, .topRight, .bottomRight:
            (minX, maxX) = (bounds.minX + width.points(in: bounds.width, complemented: true), bounds.maxX)
        case .fill:
            (minX, maxX) = (bounds.minX, bounds.maxX)
        }
        let splitY = bounds.minY + (bounds.height / 2).rounded(.down)
        let (minY, maxY) =
            switch settings.placement {
            case .topLeft, .topRight: (bounds.minY, splitY)
            case .bottomLeft, .bottomRight: (splitY, bounds.maxY)
            default: (bounds.minY, bounds.maxY)
            }

        // Two tiles share an interior gap. The top display edge stays flush.
        let margin = CGFloat(settings.gap)
        let x = minX + (minX == bounds.minX ? margin : margin / 2)
        let y = minY + (minY == bounds.minY ? 0 : margin / 2)
        let right = maxX - (maxX == bounds.maxX ? margin : margin / 2)
        let bottom = maxY - (maxY == bounds.maxY ? margin : margin / 2)
        guard right > x, bottom > y else { return nil }
        return CGRect(x: x, y: y, width: right - x, height: bottom - y)
    }

    @MainActor
    func run(in desktop: Desktop) throws(WinchError) {
        try desktop.withFocusedWindow(
            missingWindow: "No focused window to snap."
        ) { (window, original, bounds, identity, history) throws(WinchError) in
            guard let bounds else { throw WinchError("Could not find a display for the focused window.") }
            guard let target = frame(in: bounds, from: original, for: identity, continuing: history.lastSnapCycle) else {
                throw WinchError("The gap leaves no room for one or more snap regions on this display.")
            }
            guard desktop.applyFrame(target, from: original, to: window) else {
                throw WinchError("The focused window could not be snapped.")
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
                history.lastSnapCycle = SnapCycleProgress(
                    window: identity, command: settings, bounds: bounds, requested: target, applied: applied
                )
            } else {
                history.clearSnapCycle(for: identity)
            }
        }
    }
}
