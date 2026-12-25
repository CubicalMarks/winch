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
        guard let name = arguments.first else { return nil }
        let options = arguments.dropFirst()
        let command: Self? =
            switch name {
            case "focus": FocusCommand(arguments: options).map(Self.focus)
            case "move": MoveCommand(arguments: options).map(Self.move)
            case "snap": SnapCommand(arguments: options).map(Self.snap)
            case "undo": UndoCommand(arguments: options).map(Self.undo)
            case "summon": options.isEmpty ? .move(.summon) : nil
            case "zen": options.isEmpty ? .zen : nil
            default:
                options.isEmpty
                    ? WindowAction(rawValue: name).map(Self.manage)
                    : ResizeCommand(arguments: arguments[...]).map(Self.resize)
            }
        guard let command else { return nil }
        self = command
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

func positiveInteger(_ token: String) -> Int? {
    guard let number = Int(token), number > 0 else { return nil }
    return number
}

let defaultWindowStep = 10

func parseWindowStep(_ arguments: ArraySlice<String>) -> Int? {
    if arguments.isEmpty { return defaultWindowStep }
    guard arguments.count == 2, arguments.first == "-step" || arguments.first == "--step" else { return nil }
    return arguments.last.flatMap(positiveInteger)
}
