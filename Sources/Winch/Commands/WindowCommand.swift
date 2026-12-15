enum WindowCommand: Equatable {
    case focus(FocusCommand)
    case move(MoveCommand)
    case resize(ResizeCommand)

    static let usage = """
    Usage: \(FocusCommand.usage)
           \(MoveCommand.usage)
           \(ResizeCommand.usage)
    """

    init?(arguments: [String]) {
        switch arguments.first {
        case "focus":
            guard let command = FocusCommand(arguments: arguments.dropFirst()) else { return nil }
            self = .focus(command)
        case "move":
            guard let command = MoveCommand(arguments: arguments.dropFirst()) else { return nil }
            self = .move(command)
        case "increase", "decrease":
            guard let command = ResizeCommand(arguments: arguments[...]) else { return nil }
            self = .resize(command)
        default:
            return nil
        }
    }

    @MainActor
    func run(in desktop: Desktop) throws(WinchError) {
        switch self {
        case .focus(let command): command.run(in: desktop)
        case .move(let command): try command.run(in: desktop)
        case .resize(let command): try command.run(in: desktop)
        }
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
