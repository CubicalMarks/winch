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

    let args = CommandLine.arguments.dropFirst()
    if args == ["-about"] || args == ["-check-updates"] {
        let delegate = UpdateDelegate()
        NSApplication.shared.delegate = delegate
        withExtendedLifetime(delegate) { delegate.run(check: args == ["-check-updates"]) }
        return
    }

    await openSetup()
}

@MainActor
func openSetup() async {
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

await launch()
