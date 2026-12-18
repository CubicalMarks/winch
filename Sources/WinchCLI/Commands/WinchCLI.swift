import Winch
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
        guard let command = WindowCommand(arguments: arguments) else { return fail(WindowCommand.usage) }
        guard accessibility(true) else { return fail(permissionMessage) }
        guard let desktop = Desktop() else { return 1 }
        do {
            try command.run(in: desktop)
            return 0
        } catch {
            return fail(error.message)
        }
    }
}
