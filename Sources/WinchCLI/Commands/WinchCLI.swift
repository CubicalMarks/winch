@preconcurrency import ApplicationServices
import Winch

enum WinchEntryPoint {
    @MainActor
    static func run(arguments: [String]) -> Int32 {
        if arguments.first == "desktop" {
            guard let command = DesktopCommand(arguments: arguments.dropFirst()) else { return fail("Usage: \(DesktopCommand.usage)") }
            guard AXIsProcessTrusted() else { return fail("Accessibility permission required.") }
            do {
                try command.run()
                return 0
            } catch {
                return fail(error.message)
            }
        }
        guard let command = WindowCommand(arguments: arguments) else { return fail(WindowCommand.usage) }
        guard AXIsProcessTrusted() else { return fail("Accessibility permission required.") }
        guard let desktop = Desktop() else { return 1 }
        do {
            try command.run(in: desktop)
            return 0
        } catch {
            return fail(error.message)
        }
    }
}
