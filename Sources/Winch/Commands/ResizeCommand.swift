import CoreGraphics

struct ResizeCommand: Equatable {
    static let usage = "winch increase|decrease horizontal|vertical [-step POINTS]"

    enum Operation: String {
        case increase, decrease
    }

    enum Axis: String {
        case horizontal, vertical
    }

    let operation: Operation
    let axis: Axis
    let step: Int

    init?(arguments: ArraySlice<String>) {
        guard let verb = arguments.first, let axisName = arguments.dropFirst().first,
              let operation = Operation(rawValue: verb),
              let axis = Axis(rawValue: axisName),
              let step = parseWindowStep(arguments.dropFirst(2))
        else { return nil }

        self.operation = operation
        self.axis = axis
        self.step = step
    }

    @MainActor
    func run(in desktop: Desktop) throws(WinchError) {
        try desktop.updateFocusedWindow(
            missingWindow: "No focused window to resize."
        ) { (window, original, bounds) throws(WinchError) in
            guard let target = targetSize(from: original.size, within: bounds) else {
                throw WinchError("The requested resize would result in an invalid window size.")
            }
            guard let planned = positionedFrame(from: original, applying: target, within: bounds) else {
                throw WinchError("The focused window has no room to grow along this axis.")
            }
            guard applyResize(from: original, to: planned, within: bounds, on: window, in: desktop) else {
                throw WinchError("The focused window could not be resized as requested.")
            }
        }
    }

    func targetSize(from size: CGSize, within bounds: CGRect? = nil) -> CGSize? {
        let amount = CGFloat(step)
        let change = operation == .increase ? amount : -amount
        var target = size
        switch axis {
        case .horizontal: target.width += change
        case .vertical: target.height += change
        }
        if operation == .increase, let bounds {
            switch axis {
            case .horizontal: target.width = min(target.width, bounds.width)
            case .vertical: target.height = min(target.height, bounds.height)
            }
        }
        guard target.width.isFinite, target.height.isFinite,
              target.width > 0, target.height > 0
        else { return nil }
        return target
    }

    func positionedFrame(from original: CGRect, applying size: CGSize, within bounds: CGRect? = nil) -> CGRect? {
        var origin = original.origin
        let change: CGFloat
        switch axis {
        case .horizontal:
            guard size.height == original.height else { return nil }
            change = size.width - original.width
            origin.x -= change / 2
        case .vertical:
            guard size.width == original.width else { return nil }
            change = size.height - original.height
            origin.y -= change / 2
        }

        guard size.width > 0, size.height > 0, change.isFinite,
              operation == .increase ? change > 0 : change < 0
        else { return nil }
        if operation == .increase, let bounds {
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
        if window.setFrame(planned, from: original) { return true }
        guard window.canResize, window.canMove else {
            return false
        }

        return desktop.withoutEnhancedUI { suspended in
            // Make room before growing if the current origin would put the new size off-screen.
            var origin = original.origin
            if operation == .increase, let bounds {
                let overflowsFromOriginal = axis == .horizontal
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
                let result = applied == original.size && !suspended ? planned : positionedFrame(
                    from: original, applying: applied, within: bounds
                )
                if let result, result.origin == origin || window.setPosition(result.origin) {
                    return true
                }
            }

            _ = window.setSize(original.size)
            _ = window.setPosition(original.origin)
            return false
        }
    }
}
