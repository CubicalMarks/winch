import Winch

enum WindowCommand: Equatable {
    case focus(FocusCommand)
    case move(MoveCommand)
    case resize(ResizeCommand)
    case snap(SnapCommand)
    case undo(UndoCommand)
    case zen

    static let usage = """
        Usage: winch list [-json] [FILTERS]
               winch find [FILTERS]
               winch focused
               winch inspect [-json] [-id ID | -focused]
               winch focus -id ID
               \(FocusCommand.usage)
               \(MoveCommand.usage)
               winch summon
               \(ResizeCommand.usage)
               \(SnapCommand.usage)
               \(UndoCommand.usage)
               winch zen
               \(DesktopCommand.usage)
               winch -check-accessibility
               winch -version | -help

        Filters combine with AND: -app NAME -bundle ID -title TEXT -pid PID -desktop N -display N -visible -hidden -minimized
        Pipe one decimal window ID per line into inspect, focus, move, summon, increase, decrease, snap or undo.
        Direct focus takes one ID. For other targets use -id ID or -focused to override stdin.
        List prints ID, app and title as TSV. Find prints IDs and exits 1 for no matches.
        Empty pipes do nothing. Targeted desktop moves leave the current Space active.
        Example: winch find -app Safari | winch snap left

        -check-accessibility exits with 0 if access is granted or 1 otherwise, without prompting.
        Desktop last returns to the Space Winch last left on the pointer’s display. Repeat to toggle.
        Desktop prev and next exit silently with success when there is no adjacent Space.
        Desktop moves and Zen restores use snapshots to reduce flicker when Screen Recording access is available.
        If a restore fails, undo clears the remaining history for that window.
        Snap up and down keep the current column. Add -fill to use the full width (up and down only).
        Snap -cycle (left, center, right): 1/3 → 1/2 → 2/3 → 3/4 → 1/4.
        Snap -cycle (up, down): 1/2 → 2/3 → 3/4 → 1/4 → 1/3.
        """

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
            return nil
        }
    }

    @MainActor
    func run(target: Desktop? = nil) throws(WinchError) {
        switch self {
        case .focus(let command): try command.run(in: Desktop.current())
        case .move(let command): try command.run(target: target)
        case .resize(let command): try command.run(in: Desktop.current(target))
        case .snap(let command): try command.run(in: Desktop.current(target))
        case .undo(let command): try command.run(in: Desktop.current(target))
        case .zen: try Desktop.current().toggleZen()
        }
    }
}

extension Desktop {
    static func current(_ target: Desktop? = nil) throws(WinchError) -> Desktop {
        if let target { return target }
        guard let desktop = Desktop() else { throw WinchError("Could not identify the frontmost application.") }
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
