import CoreGraphics

enum WindowCommand: Equatable {
    case focus(Direction)
    case resize(WindowResize)

    init?(arguments: [String]) {
        if arguments.count == 1, let direction = Direction(rawValue: arguments[0]) {
            self = .focus(direction)
            return
        }

        guard let resize = WindowResize(arguments: arguments) else { return nil }
        self = .resize(resize)
    }
}

struct WindowResize: Equatable {
    enum Operation: String {
        case increase, decrease
    }

    enum Axis: String {
        case horizontal, vertical
    }

    let operation: Operation
    let axis: Axis
    let step: Int

    init?(arguments: [String]) {
        guard arguments.count == 2 || arguments.count == 4,
              let operation = Operation(rawValue: arguments[0]),
              let axis = Axis(rawValue: arguments[1])
        else { return nil }

        let step: Int
        if arguments.count == 4 {
            guard arguments[2] == "-step" || arguments[2] == "--step",
                  let requestedStep = Int(arguments[3]), requestedStep > 0
            else { return nil }
            step = requestedStep
        } else {
            step = 10
        }

        self.operation = operation
        self.axis = axis
        self.step = step
    }

    func targetSize(from size: CGSize, backingScale: CGFloat, within bounds: CGRect? = nil) -> CGSize? {
        let amount = CGFloat(step) / backingScale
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
}
