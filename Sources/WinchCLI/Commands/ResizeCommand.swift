import CoreGraphics
import Winch

struct ResizeCommand: Equatable {
    static func canonicalName(_ name: String) -> String {
        switch name {
        case "increase": "grow"
        case "decrease": "shrink"
        default: name
        }
    }

    enum Operation: String {
        case grow, shrink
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
            let operation = Operation(rawValue: Self.canonicalName(verb)),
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
        try desktop.updateTargetWindow(
            missingWindow: "No focused window to resize."
        ) { (window, original, bounds) throws(WinchError) -> Bool in
            guard let target = targetSize(from: original, within: bounds) else {
                throw WinchError("The requested resize would result in an invalid window size.")
            }
            guard let planned = positionedFrame(from: original, applying: target, within: bounds) else {
                throw WinchError("The window has no room to grow along this axis.")
            }
            guard applyResize(from: original, to: planned, within: bounds, on: window, in: desktop) else {
                throw WinchError("The window could not be resized as requested.")
            }
            return true
        }
    }

    func targetSize(from original: CGRect, within bounds: CGRect? = nil) -> CGSize? {
        let amount = CGFloat(step)
        let change = operation == .grow ? amount : -amount
        let limit = operation == .grow ? bounds?.size : nil
        var target = original.size
        switch axis {
        case .horizontal: target.width = min(original.width + change, limit?.width ?? .infinity)
        case .vertical: target.height = min(original.height + change, limit?.height ?? .infinity)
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
            operation == .grow ? change > 0 : change < 0
        else { return nil }
        if operation == .grow, let bounds {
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

    @MainActor
    private func applyResize(
        from original: CGRect, to planned: CGRect,
        within bounds: CGRect?, on window: AccessibleWindow, in desktop: Desktop
    ) -> Bool {
        // Anchored resizing uses the applied size to account for app rounding.
        lazy var canAdjust = window.canResize && window.canMove
        return desktop.writeFrames(from: original, to: planned, on: window, allowDirect: anchor == nil) { planned, suspended in
            guard canAdjust else { return false }
            // Make room before growing if the current origin would put the new size off-screen.
            var origin = original.origin
            if operation == .grow, let bounds {
                let overflowsFromOriginal =
                    axis == .horizontal
                    ? original.minX + planned.width > bounds.maxX
                    : original.minY + planned.height > bounds.maxY
                if overflowsFromOriginal && planned.origin != original.origin {
                    guard window.setPosition(planned.origin) else { return false }
                    origin = planned.origin
                }
            }

            guard window.setSize(planned.size) else { return false }
            let applied = window.size ?? planned.size
            // An animated app may still report its old size while applying the request.
            let result =
                applied == original.size && !suspended
                ? planned
                : positionedFrame(from: original, applying: applied, within: bounds)
            guard let result else { return false }
            // Some apps reposition themselves when AXSize changes.
            return (anchor == nil && result.origin == origin) || window.setPosition(result.origin)
        }
    }
}
