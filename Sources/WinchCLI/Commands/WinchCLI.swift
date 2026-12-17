@preconcurrency import ApplicationServices
import Winch

enum WinchEntryPoint {
    @MainActor
    static func run(arguments: [String]) -> Int32 {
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
