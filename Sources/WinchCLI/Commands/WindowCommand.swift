import Winch

enum WindowCommand: Equatable {
    case focus(FocusCommand)
    case manage(WindowAction)
    case move(MoveCommand)
    case resize(ResizeCommand)
    case snap(SnapCommand)
    case undo(UndoCommand)
    case zen

    init?(arguments: [String]) {
        switch arguments.first {
        case "focus":
            guard let command = FocusCommand(arguments: arguments.dropFirst()) else { return nil }
            self = .focus(command)
        case "move":
            guard let command = MoveCommand(arguments: arguments.dropFirst()) else { return nil }
            self = .move(command)
        case "summon":
            guard arguments.count == 1 else { return nil }
            self = .move(.summon)
        case "increase", "decrease":
            guard let command = ResizeCommand(arguments: arguments[...]) else { return nil }
            self = .resize(command)
        case "snap":
            guard let command = SnapCommand(arguments: arguments.dropFirst()) else { return nil }
            self = .snap(command)
        case "undo":
            guard let command = UndoCommand(arguments: arguments.dropFirst()) else { return nil }
            self = .undo(command)
        case "zen":
            guard arguments.count == 1 else { return nil }
            self = .zen
        default:
            guard arguments.count == 1, let action = WindowAction(rawValue: arguments[0]) else { return nil }
            self = .manage(action)
        }
    }

    @MainActor
    func run(target: Desktop? = nil, motion: WindowMotion) throws(WinchError) {
        switch self {
        case .manage(let action): try Desktop.current(target).perform(action)
        case .focus(let command): try command.run(in: Desktop.current())
        case .move(let command): try command.run(target: target, motion: motion)
        case .resize(let command): try command.run(in: Desktop.current(target, motion: motion))
        case .snap(let command): try command.run(in: Desktop.current(target, motion: motion))
        case .undo(let command): try command.run(in: Desktop.current(target, motion: motion))
        case .zen: try Desktop.current().toggleZen()
        }
    }
}

extension Desktop {
    static func current(_ target: Desktop? = nil, motion: WindowMotion = .instant) throws(WinchError) -> Desktop {
        guard var desktop = target ?? Desktop() else { throw WinchError("Could not identify the frontmost application.") }
        desktop.motion = motion
        return desktop
    }
}

let defaultWindowStep = 10

func parseWindowStep(_ arguments: ArraySlice<String>) -> Int? {
    if arguments.isEmpty { return defaultWindowStep }
    guard arguments.count == 2,
        let option = arguments.first, option == "-step" || option == "--step",
        let step = arguments.last.flatMap(Int.init), step > 0
    else { return nil }
    return step
}
