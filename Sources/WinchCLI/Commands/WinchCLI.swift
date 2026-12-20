import Winch
import WinchOutput
import WinchVersion

enum WinchEntryPoint {
    private static let permissionMessage =
        "Allow your terminal or shortcut runner in System Settings → Privacy & Security → Accessibility, then run the command again."

    @MainActor
    static func run(arguments: [String], accessibility: (Bool) -> Bool = hasAccessibilityAccess) -> Int32 {
        if arguments == ["-version"] {
            print(WinchVersion.banner("winch"))
            return 0
        }
        if arguments == ["-check-accessibility"] {
            return accessibility(false) ? 0 : 1
        }
        if arguments == ["-help"] || arguments == ["--help"] || arguments == ["-h"] {
            print(WinchVersion.banner("winch"))
            print(WindowCommand.usage)
            return 0
        }
        if arguments.first == "desktop" {
            guard let command = DesktopCommand(arguments: arguments.dropFirst()) else { return fail("Usage: \(DesktopCommand.usage)") }
            guard accessibility(true) else { return fail(permissionMessage) }
            do {
                try command.run()
                return 0
            } catch {
                return fail(error.message)
            }
        }
        do throws(WinchError) {
            if arguments.first == "list" || arguments.first == "find" {
                guard let query = WindowQuery(arguments: arguments) else { return fail(WindowCommand.usage) }
                guard accessibility(true) else { return fail(permissionMessage) }
                return try query.run(Desktop.current().windowInfo(includeInactive: query.includeInactive, pid: query.pid))
            }
            if arguments == ["focused"] {
                guard accessibility(true) else { return fail(permissionMessage) }
                guard let id = try Desktop.current().focusedWindow?.id else { return fail("No focused window.") }
                print(id)
                return 0
            }
            let pipeline = try WindowPipeline(arguments: arguments)
            if pipeline.ids == [] {
                if case .inspect(json: true) = pipeline.action { print("[]") }
                return 0
            }
            guard accessibility(true) else { return fail(permissionMessage) }
            return try pipeline.run()
        } catch {
            return fail(error.message)
        }
    }
}
