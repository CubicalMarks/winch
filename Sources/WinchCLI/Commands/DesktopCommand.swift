import Winch

func oneBasedNumber(_ token: String) -> Int? {
    guard let number = Int(token), number > 0 else { return nil }
    return number
}

struct DesktopCommand {
    static let usage = "winch desktop prev|next|last|<number> [-display N]"

    let display: Int?
    let selection: SpaceSelection

    init?(arguments: ArraySlice<String>) {
        var args = arguments
        guard let argument = args.popFirst() else { return nil }
        if args.isEmpty {
            display = nil
        } else {
            guard args.count == 2, args.popFirst() == "-display", let number = args.first.flatMap(oneBasedNumber) else {
                return nil
            }
            display = number
        }
        switch argument {
        case "prev": selection = .previous
        case "next": selection = .next
        case "last": selection = .last
        default:
            guard let number = oneBasedNumber(argument) else { return nil }
            selection = .number(number)
        }
    }

    @MainActor
    func run() throws(WinchError) {
        guard let spaces = Spaces() else { throw WinchError("Space switching is unavailable on this macOS version.") }
        try spaces.switchSpace(selection, display: display)
    }
}
