import Winch

struct DesktopCommand {
    static let usage = "winch desktop prev|next|<number>"

    let selection: SpaceSelection

    init?(arguments: ArraySlice<String>) {
        guard arguments.count == 1, let argument = arguments.first else { return nil }
        switch argument {
        case "prev": selection = .previous
        case "next": selection = .next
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
