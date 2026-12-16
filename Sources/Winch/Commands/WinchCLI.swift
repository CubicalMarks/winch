@preconcurrency import ApplicationServices
import Foundation

package enum WinchEntryPoint {
    @MainActor
    package static func run(arguments: [String]) -> Int32 {
        if arguments.first == "switch" {
            return runSwitcher(arguments: Array(arguments.dropFirst()), invocation: "winch switch")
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

    @MainActor
    package static func runSwitcher(arguments: [String], invocation: String = "winch-switch") -> Int32 {
        let usage = SwitchCommand.usage(invocation: invocation)
        if arguments == ["-help"] || arguments == ["--help"] || arguments == ["-h"] {
            print(usage)
            return 0
        }
        guard let command = SwitchCommand(arguments: arguments) else { return fail(usage) }
        if command.requestPreviewAccess {
            return requestSwitcherPreviewAccess()
        }
        do {
            try withSwitcherLaunch(hold: command.hold) { (cycles) throws(WinchError) in
                let accessibilityOptions = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
                guard AXIsProcessTrustedWithOptions(accessibilityOptions as CFDictionary) else {
                    throw WinchError("Allow Accessibility access in System Settings → Privacy & Security, then run \(invocation) again.")
                }
                try command.run(cycles: cycles)
            }
            return 0
        } catch {
            return fail(error.message)
        }
    }
}

@discardableResult
func fail(_ message: String) -> Int32 {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    return 1
}
