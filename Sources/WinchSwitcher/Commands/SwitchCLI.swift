import Winch
import WinchOutput
import WinchVersion

package enum WinchSwitchEntryPoint {
    @MainActor
    package static func run(arguments: [String]) -> Int32 {
        if WinchVersion.printInfo(for: "winch-switch", arguments: arguments, help: SwitchCommand.usage) { return 0 }
        guard let command = SwitchCommand(arguments: arguments) else { return fail(SwitchCommand.usage) }
        if command.requestPreviewAccess {
            return requestSwitcherPreviewAccess()
        }
        // Release the switcher lock and hand off focus before draining screenshots.
        defer { SwitchCaptureDrain.shared.waitForCompletion() }
        do {
            try withSwitcherLaunch(hold: command.hold, reverse: command.reverse) { (cycles) throws(WinchError) in
                guard hasAccessibilityAccess(prompt: true) else {
                    throw WinchError("Allow Accessibility access in System Settings → Privacy & Security, then run winch-switch again.")
                }
                try command.run(cycles: cycles)
            }
            return 0
        } catch {
            return fail(error.message)
        }
    }
}
