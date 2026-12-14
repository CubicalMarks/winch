import ApplicationServices
import Foundation

private func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

guard let command = WindowCommand(arguments: Array(CommandLine.arguments.dropFirst())) else {
    fail(WindowCommand.usage)
}

guard AXIsProcessTrusted() else {
    fail("Accessibility permission required.")
}

guard let desktop = Desktop() else {
    exit(1)
}

do {
    try command.run(in: desktop)
} catch {
    fail(error.message)
}
