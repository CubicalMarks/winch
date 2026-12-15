import CoreGraphics

struct MoveCommand: Equatable {
    static let usage = "winch move left|right|up|down [-step POINTS] [-force]"

    let direction: Direction
    let step: Int
    var force = false

    @MainActor
    func run(in desktop: Desktop) throws(WinchError) {
        try desktop.updateFocusedWindow(
            missingWindow: "No focused window to move."
        ) { (window, original, bounds) throws(WinchError) -> Bool in
            let destination = position(from: original, within: bounds)
            if destination == original.origin { return false }

            guard window.canMove else {
                throw WinchError("The focused window does not support moving.")
            }
            let moved = desktop.withoutEnhancedUI { _ in window.setPosition(destination) }
            guard moved else {
                throw WinchError("The focused window could not be moved as requested.")
            }
            return true
        }
    }

    func position(from frame: CGRect, within bounds: CGRect? = nil) -> CGPoint {
        let distance = CGFloat(step)

        func advance(_ origin: CGFloat, by offset: CGFloat, limit: CGFloat?) -> CGFloat {
            let destination = origin + offset
            guard !force, let limit else { return destination }

            // An overhanging window can move back in, but a limit never reverses the requested move.
            if offset < 0 {
                return min(origin, max(destination, limit))
            }
            return max(origin, min(destination, limit))
        }

        var position = frame.origin
        switch direction {
        case .left:
            position.x = advance(position.x, by: -distance, limit: bounds?.minX)
        case .right:
            position.x = advance(position.x, by: distance, limit: bounds.map { $0.maxX - frame.width })
        case .up:
            position.y = advance(position.y, by: -distance, limit: bounds?.minY)
        case .down:
            position.y = advance(position.y, by: distance, limit: bounds.map { $0.maxY - frame.height })
        }
        return position
    }
}

extension MoveCommand {
    init?(arguments: ArraySlice<String>) {
        guard let value = arguments.first, let direction = Direction(rawValue: value) else {
            return nil
        }

        var options = arguments.dropFirst()
        let force: Bool
        switch (options.first, options.last) {
        case ("-force", _), ("--force", _):
            options = options.dropFirst()
            force = true
        case (_, "-force"), (_, "--force"):
            options = options.dropLast()
            force = true
        default:
            force = false
        }

        guard let step = parseWindowStep(options) else { return nil }
        self.init(direction: direction, step: step, force: force)
    }
}
