@preconcurrency import ApplicationServices
import Winch
import WinchOutput
import WinchVersion

package enum WinchSwitchEntryPoint {
    @MainActor
    package static func run(arguments: [String]) -> Int32 {
        let usage = SwitchCommand.usage
        if arguments == ["-version"] {
            print(WinchVersion.banner("winch-switch"))
            return 0
        }
        if arguments == ["-help"] || arguments == ["--help"] || arguments == ["-h"] {
            print(WinchVersion.banner("winch-switch"))
            print(usage)
            return 0
        }
        guard let command = SwitchCommand(arguments: arguments) else { return fail(usage) }
        if command.requestPreviewAccess {
            return requestSwitcherPreviewAccess()
        }
        // Release the switcher lock and hand off focus before draining screenshots.
        defer { SwitchCaptureDrain.shared.waitForCompletion() }
        do {
            try withSwitcherLaunch(hold: command.hold, reverse: command.reverse) { (cycles) throws(WinchError) in
                let accessibilityOptions = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
                guard AXIsProcessTrustedWithOptions(accessibilityOptions as CFDictionary) else {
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
