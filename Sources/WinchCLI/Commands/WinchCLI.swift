import Winch
import WinchOutput
import WinchVersion

enum WinchEntryPoint {
    private static let permissionMessage =
        "Allow your terminal or shortcut runner in System Settings → Privacy & Security → Accessibility, then run the command again."

    @MainActor
    static func run(arguments: [String], accessibility: (Bool) -> Bool = hasAccessibilityAccess, loadSpaces: () -> Spaces? = Spaces.init)
        -> Int32
    {
        if arguments == ["-version"] {
            print(WinchVersion.banner("winch"))
            return 0
        }
        if arguments == ["-check-accessibility"] {
            return accessibility(false) ? 0 : 1
        }
        if let flag = arguments.last, ["-help", "--help", "-h"].contains(flag) {
            if arguments.count == 1 {
                print(WinchVersion.banner("winch"))
                print(CommandHelp.overview)
                return 0
            }
            if arguments.count == 2, let topic = CommandHelp(command: arguments[0]), !(topic == .geometry && flag == "-h") {
                print(topic.text)
                return 0
            }
        }
        if arguments.first == "desktop" {
            guard let command = DesktopCommand(arguments: arguments.dropFirst()) else {
                return fail(CommandHelp.usageError(arguments.first))
            }
            guard accessibility(true) else { return fail(permissionMessage) }
            do {
                try command.run()
                return 0
            } catch {
                return fail(error.message)
            }
        }
        do throws(WinchError) {
            if arguments.first == "displays" || arguments.first == "desktops" {
                guard let query = TopologyCommand(arguments) else { throw WinchError(CommandHelp.usageError(arguments.first)) }
                try query.run(spaces: loadSpaces(), accessibility: accessibility)
                return 0
            }
            if arguments.first == "list" || arguments.first == "find" {
                guard let query = WindowQuery(arguments: arguments) else { throw WinchError(CommandHelp.usageError(arguments.first)) }
                guard accessibility(true) else { throw WinchError(permissionMessage) }
                let spaces = loadSpaces()
                guard !query.includeInactive || spaces != nil else {
                    throw WinchError("Cannot use -desktop because macOS Space information is unavailable.")
                }
                let windows = try Desktop.current().windowInfo(
                    spaces: spaces, includeInactive: query.includeInactive, pid: query.pid, matchesApplication: query.matchesApplication)
                return try query.run(windows)
            }
            if arguments == ["focused"] {
                guard accessibility(true) else { return fail(permissionMessage) }
                guard let id = try Desktop.current().focusedWindow?.id else { return fail("No focused window.") }
                print(id)
                return 0
            }
            let pipeline = try WindowPipeline(arguments: arguments)
            if pipeline.ids != [], !accessibility(true) { return fail(permissionMessage) }
            return try pipeline.run()
        } catch {
            return fail(error.message, status: arguments.first == "find" ? 2 : 1)
        }
    }
}
