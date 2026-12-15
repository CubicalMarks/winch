import CoreGraphics

enum MoveCommand: Equatable {
    static let usage = "winch move left|right|up|down [-step POINTS] [-force]\n       winch move center"

    case directional(Direction, step: Int, force: Bool)
    case center

    init(direction: Direction, step: Int, force: Bool = false) {
        self = .directional(direction, step: step, force: force)
    }

    @MainActor
    func run(in desktop: Desktop) throws(WinchError) {
        try desktop.updateFocusedWindow(
            missingWindow: "No focused window to move."
        ) { (window, original, bounds) throws(WinchError) -> Bool in
            guard let destination = position(from: original, within: bounds) else {
                throw WinchError("Could not find a display for the focused window.")
            }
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

    func position(from frame: CGRect, within bounds: CGRect? = nil) -> CGPoint? {
        guard case .directional(let direction, let step, let force) = self else {
            return bounds.map { CGPoint(x: $0.midX - frame.width / 2, y: $0.midY - frame.height / 2) }
        }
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
        guard let value = arguments.first else { return nil }
        if value == "center" {
            guard arguments.count == 1 else { return nil }
            self = .center
            return
        }
        guard let direction = Direction(rawValue: value) else { return nil }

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
