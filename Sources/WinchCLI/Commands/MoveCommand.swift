import CoreGraphics
import Winch

enum MoveCommand: Equatable {
    static let usage = """
        winch move left|right|up|down [-step POINTS] [-force] [-smooth [MS]]
               winch move center [-smooth [MS]]
               winch move edge left|right|up|down [-smooth [MS]]
               winch move display left|right|up|down|<number> [-smooth [MS]]
               winch move desktop prev|next|<number>
        """

    case directional(Direction, step: Int, force: Bool)
    case edge(Direction)
    case display(DisplayDestination)
    case desktop(SpaceSelection)
    case center
    case summon

    init(direction: Direction, step: Int, force: Bool = false) {
        self = .directional(direction, step: step, force: force)
    }

    @MainActor
    func run(target: Desktop? = nil, motion: WindowMotion) throws(WinchError) {
        if case .desktop(let selection) = self {
            try Desktop.moveToDesktop(selection, target: target)
            return
        }
        let desktop = try Desktop.current(target, motion: motion)
        if case .display(let destination) = self {
            try desktop.moveToDisplay(destination)
            return
        }
        try desktop.updateTargetWindow(
            missingWindow: "No focused window to move.",
            confirmationTimeout: self == .summon ? WindowFrameConfirmation.animatedTimeout : WindowFrameConfirmation.standardTimeout
        ) { (window, original, bounds) throws(WinchError) -> Bool in
            let pointer = self == .summon ? desktop.pointerLocation : nil
            guard let destination = position(from: original, within: bounds, pointer: pointer) else {
                throw WinchError(
                    self == .summon
                        ? "Could not read the pointer location."
                        : "Could not find a display for the window."
                )
            }
            if destination == original.origin { return false }

            guard window.canMove else {
                throw WinchError("The window does not support moving.")
            }
            let moved = desktop.withoutEnhancedUI { _ in
                desktop.motion.apply(from: original, to: CGRect(origin: destination, size: original.size)) {
                    window.setPosition($0.origin)
                }
            }
            guard moved else {
                throw WinchError("The window could not be moved as requested.")
            }
            return true
        }
    }

    func position(from frame: CGRect, within bounds: CGRect? = nil, pointer: CGPoint? = nil) -> CGPoint? {
        switch self {
        case .desktop, .display: return nil
        case .center, .summon:
            let center = self == .summon ? pointer : bounds.map { CGPoint(x: $0.midX, y: $0.midY) }
            return center.map { CGPoint(x: $0.x - frame.width / 2, y: $0.y - frame.height / 2) }
        case .edge(let direction):
            guard let bounds else { return nil }
            return switch direction {
            case .left: CGPoint(x: bounds.minX, y: frame.minY)
            case .right: CGPoint(x: bounds.maxX - frame.width, y: frame.minY)
            case .up: CGPoint(x: frame.minX, y: bounds.minY)
            case .down: CGPoint(x: frame.minX, y: bounds.maxY - frame.height)
            }
        case .directional(let direction, let step, let force):
            return stepPosition(from: frame, toward: direction, by: CGFloat(step), within: bounds, force: force)
        }
    }

    private func stepPosition(
        from frame: CGRect, toward direction: Direction, by distance: CGFloat, within bounds: CGRect?, force: Bool
    ) -> CGPoint {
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
        if value == "desktop" {
            guard let command = DesktopCommand(arguments: arguments.dropFirst()), command.display == nil, command.selection != .last
            else { return nil }
            self = .desktop(command.selection)
            return
        }
        if value == "display", arguments.count == 2, let token = arguments.last, let number = Int(token), number > 0 {
            self = .display(.number(number))
            return
        }
        if value == "edge" || value == "display" {
            guard arguments.count == 2, let direction = arguments.last.flatMap(Direction.init(rawValue:)) else {
                return nil
            }
            self = value == "edge" ? .edge(direction) : .display(.direction(direction))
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
