import AppKit

@MainActor
func alert(_ title: String, _ detail: String) {
    NSApplication.shared.activate()
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = detail
    alert.runModal()
}

@MainActor
func launch() async {
    let app = Bundle.main.bundleURL
    let userApps = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications")
    let folder = app.deletingLastPathComponent().resolvingSymlinksInPath()
    guard [URL(fileURLWithPath: "/Applications"), userApps].contains(where: { $0.resolvingSymlinksInPath().path == folder.path }) else {
        alert("Move Winch to Applications", "Drag Winch.app into Applications or ~/Applications, then open it there to set up shortcuts.")
        return
    }

    let workspace = NSWorkspace.shared
    guard let terminal = workspace.urlForApplication(withBundleIdentifier: "com.apple.Terminal"),
        let setup = Bundle.main.url(forResource: "Setup", withExtension: "command")
    else {
        alert("Couldn’t open Winch setup", "Check that Terminal and Winch are installed.")
        return
    }
    do {
        _ = try await workspace.open([setup], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    } catch {
        alert("Couldn’t open Terminal", error.localizedDescription)
    }
}

// Setup can verify a live event tap even if the agent couldn't write its PID file.
// This reads tap metadata only. It never creates a tap or requests input access.
func hasKeyboardTap(pid: pid_t) -> Bool {
    var count: UInt32 = 0
    guard CGGetEventTapList(0, nil, &count) == .success, count > 0 else { return false }
    var taps = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(count))
    let capacity = count
    guard CGGetEventTapList(capacity, &taps, &count) == .success else { return false }
    let keyDown: CGEventMask = 1 << CGEventType.keyDown.rawValue
    return taps.prefix(Int(count)).contains {
        $0.tappingProcess == pid && $0.enabled && $0.tapPoint == .cgSessionEventTap && $0.eventsOfInterest & keyDown != 0
    }
}

if CommandLine.arguments.dropFirst().first == "--check-keyboard-tap" {
    guard CommandLine.arguments.count == 3, let pid = pid_t(CommandLine.arguments[2]), pid > 0 else { exit(1) }
    exit(hasKeyboardTap(pid: pid) ? 0 : 1)
}

await launch()
