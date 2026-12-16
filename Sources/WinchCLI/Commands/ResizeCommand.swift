import CoreGraphics
import Winch

struct ResizeCommand: Equatable {
    static let usage = "winch increase|decrease horizontal|vertical [-step POINTS] [-anchor ANCHOR]"

    enum Operation: String {
        case increase, decrease
    }

    enum Axis: String {
        case horizontal, vertical
    }

    enum Anchor: String {
        case topLeft, top, topRight, left, center, right, bottomLeft, bottom, bottomRight

        func fraction(along axis: Axis) -> CGFloat {
            switch (axis, self) {
            case (.horizontal, .topLeft), (.horizontal, .left), (.horizontal, .bottomLeft),
                (.vertical, .topLeft), (.vertical, .top), (.vertical, .topRight):
                return 0
            case (.horizontal, .topRight), (.horizontal, .right), (.horizontal, .bottomRight),
                (.vertical, .bottomLeft), (.vertical, .bottom), (.vertical, .bottomRight):
                return 1
            default:
                return 0.5
            }
        }
    }

    let operation: Operation
    let axis: Axis
    let step: Int
    let anchor: Anchor?

    init?(arguments: ArraySlice<String>) {
        guard let verb = arguments.first, let axisName = arguments.dropFirst().first,
            let operation = Operation(rawValue: verb),
            let axis = Axis(rawValue: axisName)
        else { return nil }

        var options = arguments.dropFirst(2)
        var step: Int?
        var anchor: Anchor?
        while let option = options.first {
            let pair = options.prefix(2)
            guard pair.count == 2, let value = pair.last else { return nil }
            switch option {
            case "-step", "--step":
                guard step == nil, let points = parseWindowStep(pair) else { return nil }
                step = points
            case "-anchor", "--anchor":
                guard anchor == nil, let selected = Anchor(rawValue: value) else { return nil }
                anchor = selected
            default:
                return nil
            }
            options = options.dropFirst(2)
        }

        self.operation = operation
        self.axis = axis
        self.step = step ?? defaultWindowStep
        self.anchor = anchor
    }

    @MainActor
    func run(in desktop: Desktop) throws(WinchError) {
        try desktop.updateFocusedWindow(
            missingWindow: "No focused window to resize."
        ) { (window, original, bounds) throws(WinchError) -> Bool in
            guard let target = targetSize(from: original, within: bounds) else {
                throw WinchError("The requested resize would result in an invalid window size.")
            }
            guard let planned = positionedFrame(from: original, applying: target, within: bounds) else {
                throw WinchError("The focused window has no room to grow along this axis.")
            }
            guard applyResize(from: original, to: planned, within: bounds, on: window, in: desktop) else {
                throw WinchError("The focused window could not be resized as requested.")
            }
            return true
        }
    }

    func targetSize(from original: CGRect, within bounds: CGRect? = nil) -> CGSize? {
        let amount = CGFloat(step)
        let change = operation == .increase ? amount : -amount
        var target = original.size
        switch axis {
        case .horizontal: target.width += change
        case .vertical: target.height += change
        }
        if operation == .increase, let bounds {
            let limit = maximumLength(from: original, within: bounds)
            switch axis {
            case .horizontal: target.width = min(target.width, limit)
            case .vertical: target.height = min(target.height, limit)
            }
        }
        guard target.width.isFinite, target.height.isFinite,
            target.width > 0, target.height > 0
        else { return nil }
        return target
    }

    func positionedFrame(from original: CGRect, applying size: CGSize, within bounds: CGRect? = nil) -> CGRect? {
        var origin = original.origin
        let fraction = (anchor ?? .center).fraction(along: axis)
        let change: CGFloat
        switch axis {
        case .horizontal:
            guard size.height == original.height else { return nil }
            change = size.width - original.width
            origin.x -= change * fraction
        case .vertical:
            guard size.width == original.width else { return nil }
            change = size.height - original.height
            origin.y -= change * fraction
        }

        guard size.width > 0, size.height > 0, change.isFinite,
            operation == .increase ? change > 0 : change < 0
        else { return nil }
        if operation == .increase, let bounds {
            if anchor != nil {
                let length = axis == .horizontal ? size.width : size.height
                guard length <= maximumLength(from: original, within: bounds) else { return nil }
                return CGRect(origin: origin, size: size)
            }

            // Moving the window toward the free edge preserves the full growth.
            switch axis {
            case .horizontal:
                guard size.width <= bounds.width else { return nil }
                origin.x = min(max(origin.x, bounds.minX), bounds.maxX - size.width)
            case .vertical:
                guard size.height <= bounds.height else { return nil }
                origin.y = min(max(origin.y, bounds.minY), bounds.maxY - size.height)
            }
        }
        return CGRect(origin: origin, size: size)
    }

    private func maximumLength(from original: CGRect, within bounds: CGRect) -> CGFloat {
        let (nearRoom, farRoom, displayLength, windowLength) =
            switch axis {
            case .horizontal:
                (original.minX - bounds.minX, bounds.maxX - original.maxX, bounds.width, original.width)
            case .vertical:
                (original.minY - bounds.minY, bounds.maxY - original.maxY, bounds.height, original.height)
            }
        guard let anchor else { return displayLength }

        // Only moving edges consume room on the display.
        switch anchor.fraction(along: axis) {
        case 0: return windowLength + max(0, farRoom)
        case 1: return windowLength + max(0, nearRoom)
        default: return windowLength + max(0, 2 * min(nearRoom, farRoom))
        }
    }

    @MainActor
    private func applyResize(
        from original: CGRect, to planned: CGRect,
        within bounds: CGRect?, on window: AccessibleWindow, in desktop: Desktop
    ) -> Bool {
        // Anchored resizing uses the applied size to account for app rounding.
        if anchor == nil, window.setFrame(planned, from: original) { return true }
        guard window.canResize, window.canMove else {
            return false
        }

        return desktop.withoutEnhancedUI { suspended in
            // Make room before growing if the current origin would put the new size off-screen.
            var origin = original.origin
            if operation == .increase, let bounds {
                let overflowsFromOriginal =
                    axis == .horizontal
                    ? original.minX + planned.width > bounds.maxX
                    : original.minY + planned.height > bounds.maxY
                if overflowsFromOriginal && planned.origin != original.origin {
                    guard window.setPosition(planned.origin) else { return false }
                    origin = planned.origin
                }
            }

            if window.setSize(planned.size) {
                let applied = window.size ?? planned.size
                // An animated app may still report its old size while applying the request.
                let result =
                    applied == original.size && !suspended
                    ? planned
                    : positionedFrame(
                        from: original, applying: applied, within: bounds
                    )
                // Some apps reposition themselves when AXSize changes.
                if let result, (anchor == nil && result.origin == origin) || window.setPosition(result.origin) {
                    return true
                }
            }

            _ = window.setSize(original.size)
            _ = window.setPosition(original.origin)
            return false
        }
    }
}
