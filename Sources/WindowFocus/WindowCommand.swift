import CoreGraphics

enum WindowCommand: Equatable {
    case focus(Direction)
    case move(WindowMove)
    case resize(WindowResize)

    init?(arguments: [String]) {
        if arguments.count == 1, let direction = Direction(rawValue: arguments[0]) {
            self = .focus(direction)
            return
        }

        if arguments.first == "move" {
            guard arguments.count >= 2,
                  let direction = Direction(rawValue: arguments[1]),
                  let step = parseWindowStep(arguments.dropFirst(2))
            else { return nil }

            self = .move(WindowMove(direction: direction, step: step))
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

    func position(from origin: CGPoint, backingScale: CGFloat) -> CGPoint {
        let distance = CGFloat(step) / backingScale
        switch direction {
        case .left: return CGPoint(x: origin.x - distance, y: origin.y)
        case .right: return CGPoint(x: origin.x + distance, y: origin.y)
        case .up: return CGPoint(x: origin.x, y: origin.y - distance)
        case .down: return CGPoint(x: origin.x, y: origin.y + distance)
        }
    }
}
