import CoreGraphics

enum WindowCommand: Equatable {
    case focus(Direction)
    case move(WindowMove)
    case resize(WindowResize)

    init?(arguments: [String]) {
        if arguments.first == "focus" {
            guard arguments.count == 2, let direction = Direction(rawValue: arguments[1]) else {
                return nil
            }

            self = .focus(direction)
            return
        }

        if arguments.first == "move" {
            guard arguments.count >= 2, let direction = Direction(rawValue: arguments[1]) else {
                return nil
            }

            var options = arguments.dropFirst(2)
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
            self = .move(WindowMove(direction: direction, step: step, force: force))
            return
        }

        guard let resize = WindowResize(arguments: arguments) else { return nil }
        self = .resize(resize)
    }
}

func parseWindowStep(_ arguments: ArraySlice<String>) -> Int? {
    if arguments.isEmpty { return 10 }
    guard arguments.count == 2,
          let option = arguments.first, option == "-step" || option == "--step",
          let step = arguments.last.flatMap(Int.init), step > 0
    else { return nil }
    return step
}

struct WindowMove: Equatable {
    let direction: Direction
    let step: Int
    var force = false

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
