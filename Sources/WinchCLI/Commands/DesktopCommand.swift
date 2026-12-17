import Winch

struct DesktopCommand {
    static let usage = "winch desktop left|right|<number>"

    let selection: SpaceSelection

    init?(arguments: ArraySlice<String>) {
        guard arguments.count == 1, let argument = arguments.first else { return nil }
        switch argument {
        case "left": selection = .left
        case "right": selection = .right
        default:
            guard let number = Int(argument), number > 0 else { return nil }
            selection = .number(number)
        }
    }

    @MainActor
    func run() throws(WinchError) {
        guard let spaces = Spaces() else { throw WinchError("Space switching is unavailable on this macOS version.") }
        try spaces.switchSpace(selection)
    }
}
