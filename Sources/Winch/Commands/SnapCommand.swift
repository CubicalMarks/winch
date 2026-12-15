import CoreGraphics

struct SnapCommand: Equatable {
    static let usage = "winch snap left|right|topLeft|topRight|bottomLeft|bottomRight|fill [-cycle [all|thirds|fourths]] [-gap POINTS]"

    enum Placement: String {
        case left, right, topLeft, topRight, bottomLeft, bottomRight, fill
    }

    private enum Width: Int {
        // Twelfths give the complementary fractions a common split coordinate.
        case quarter = 3, third = 4, half = 6, twoThirds = 8, threeQuarters = 9

        func split(in bounds: CGRect, fromRight: Bool) -> CGFloat {
            let units = fromRight ? 12 - rawValue : rawValue
            return bounds.minX + (bounds.width * CGFloat(units) / 12).rounded(.down)
        }
    }

    private enum Cycle: String {
        case all, thirds, fourths

        var widths: [Width] {
            switch self {
            case .all: [.half, .twoThirds, .threeQuarters, .quarter, .third]
            case .thirds: [.half, .twoThirds, .third]
            case .fourths: [.half, .threeQuarters, .quarter]
            }
        }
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
                guard cycle == nil, placement == .left || placement == .right else { return nil }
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

    func frame(in bounds: CGRect, from original: CGRect? = nil) -> CGRect? {
        let widths = cycle?.widths ?? [.half]
        let targets = widths.compactMap { frame(in: bounds, width: $0) }
        guard targets.count == widths.count, let first = targets.first else { return nil }
        guard cycle != nil, let original else { return first }

        // Apps may constrain the height or round their horizontal size to a resize increment.
        let fromRight = placement == .right
        let anchoredEdge = fromRight ? original.maxX : original.minX
        let tolerance: CGFloat = 16
        let current = targets.indices.filter { index in
            let target = targets[index]
            let targetEdge = fromRight ? target.maxX : target.minX
            return abs(anchoredEdge - targetEdge) <= tolerance
                && abs(original.width - target.width) <= tolerance
        }.min { first, second in
            abs(original.width - targets[first].width) < abs(original.width - targets[second].width)
        }
        guard let current else { return first }
        return targets[(current + 1) % targets.count]
    }

    private func frame(in bounds: CGRect, width: Width) -> CGRect? {
        let (minX, maxX) = switch placement {
        case .left, .topLeft, .bottomLeft: (bounds.minX, width.split(in: bounds, fromRight: false))
        case .right, .topRight, .bottomRight: (width.split(in: bounds, fromRight: true), bounds.maxX)
        case .fill: (bounds.minX, bounds.maxX)
        }
        let splitY = bounds.minY + (bounds.height / 2).rounded(.down)
        let (minY, maxY) = switch placement {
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
        try desktop.updateFocusedWindow(
            missingWindow: "No focused window to snap.",
            confirmationTimeout: placement == .fill ? .milliseconds(250) : .milliseconds(20)
        ) { (window, original, bounds) throws(WinchError) -> Bool in
            guard let bounds else { throw WinchError("Could not find a display for the focused window.") }
            guard let target = frame(in: bounds, from: original) else {
                throw WinchError("The gap leaves no room for one or more snap regions on this display.")
            }
            if target == original { return false }

            guard desktop.applyFrame(target, from: original, to: window) else {
                throw WinchError("The focused window could not be snapped.")
            }
            return true
        }
    }
}
