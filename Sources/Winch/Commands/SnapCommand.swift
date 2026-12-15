import CoreGraphics

struct SnapCommand: Codable, Equatable {
    static let usage =
        "winch snap left|center|right|topLeft|topRight|bottomLeft|bottomRight|fill"
        + " [-cycle [all|thirds|fourths]] [-gap POINTS]"

    private enum Placement: String, Codable {
        case left, center, right, topLeft, topRight, bottomLeft, bottomRight, fill
    }

    private enum Width: Int {
        // Twelfths give the complementary fractions a common split coordinate.
        case quarter = 3
        case third = 4
        case half = 6
        case twoThirds = 8
        case threeQuarters = 9

        func points(in width: CGFloat, complemented: Bool = false) -> CGFloat {
            let units = complemented ? 12 - rawValue : rawValue
            return (width * CGFloat(units) / 12).rounded(.down)
        }
    }

    private enum Cycle: String, Codable {
        case all, thirds, fourths

        var widths: [Width] {
            switch self {
            case .all: [.half, .twoThirds, .threeQuarters, .quarter, .third]
            case .thirds: [.half, .twoThirds, .third]
            case .fourths: [.half, .threeQuarters, .quarter]
            }
        }
    }

    struct CycleProgress: Codable, Equatable {
        let window: WindowIdentity
        let command: SnapCommand
        let bounds: CGRect
        let requested: CGRect
        let applied: CGRect
    }

    private let placement: Placement
    private let cycle: Cycle?
    private let gap: Int

    init?(arguments: ArraySlice<String>) {
        guard let name = arguments.first, let placement = Placement(rawValue: name) else { return nil }

        var options = arguments.dropFirst()
        var cycle: Cycle?
        var gap: Int?
        while let option = options.popFirst() {
            switch option {
            case "-cycle", "--cycle":
                guard cycle == nil, [.left, .center, .right].contains(placement) else { return nil }
                if let value = options.first, !value.hasPrefix("-") {
                    guard let preset = Cycle(rawValue: value) else { return nil }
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

        self.placement = placement
        self.cycle = cycle
        self.gap = gap ?? 0
    }

    func frame(
        in bounds: CGRect, from original: CGRect? = nil,
        for window: WindowIdentity? = nil, continuing progress: CycleProgress? = nil
    ) -> CGRect? {
        let widths = cycle?.widths ?? [.half]
        let targets = widths.compactMap { frame(in: bounds, width: $0) }
        guard targets.count == widths.count, let first = targets.first else { return nil }
        guard cycle != nil, let original else { return first }
        if let progress, progress.window == window, progress.command == self,
            progress.bounds == bounds, progress.applied == original,
            let current = targets.firstIndex(of: progress.requested)
        {
            return targets[(current + 1) % targets.count]
        }

        // Apps may constrain the height or round their horizontal size to a resize increment.
        let anchor = horizontalAnchor(of: original)
        let tolerance: CGFloat = 16
        let current = targets.indices.filter { index in
            let target = targets[index]
            return abs(anchor - horizontalAnchor(of: target)) <= tolerance
                && abs(original.width - target.width) <= tolerance
        }.min { first, second in
            abs(original.width - targets[first].width) < abs(original.width - targets[second].width)
        }
        guard let current else { return first }
        return targets[(current + 1) % targets.count]
    }

    private func horizontalAnchor(of frame: CGRect) -> CGFloat {
        switch placement {
        case .right: frame.maxX
        case .center: frame.midX
        default: frame.minX
        }
    }

    private func frame(in bounds: CGRect, width: Width) -> CGRect? {
        let (minX, maxX): (CGFloat, CGFloat)
        switch placement {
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
            switch placement {
            case .topLeft, .topRight: (bounds.minY, splitY)
            case .bottomLeft, .bottomRight: (splitY, bounds.maxY)
            default: (bounds.minY, bounds.maxY)
            }

        // Two tiles share an interior gap. The top display edge stays flush.
        let margin = CGFloat(gap)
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

            let timeout: Duration = placement == .fill ? .milliseconds(250) : .milliseconds(20)
            let applied = target == original ? original : window.frameAfterUpdate(from: original, timeout: timeout)
            guard let applied else { return }
            if applied != original {
                history.recordFrame(original, for: identity)
            }
            if cycle != nil {
                // A step can advance even if the app left the window at its minimum size.
                history.lastSnapCycle = CycleProgress(
                    window: identity, command: self, bounds: bounds, requested: target, applied: applied
                )
            } else {
                history.clearSnapCycle(for: identity)
            }
        }
    }
}
