import Darwin
import Foundation
import WinchVersion

let usage = """
    Usage: winch-hotkey [-config PATH]
           winch-hotkey -check [PATH]
           winch-hotkey (-edit | -edit-cli) [-config PATH]
           winch-hotkey -watch | -watch-cli
           winch-hotkey -menu [show|hide]
           winch-hotkey -track-focus [on|off]
           winch-hotkey -reload | -restart | -pause | -resume | -status
           winch-hotkey -config-path | -check-agent PLIST
           winch-hotkey -help | -version

    Listener
      -config PATH        Read bindings from PATH instead of searching.
      -check [PATH]       Validate bindings and shell syntax without starting.
      -edit               Open or focus the graphical editor for this config.
      -edit-cli           Edit shortcuts with $EDITOR, $VISUAL or vi.
      -watch              Test shortcuts in the key inspector.
      -watch-cli          Test shortcuts in the foreground terminal.

    Editors use the agent config or shell default unless given -config PATH.
    Both watch modes intercept shortcuts. Escape exits either mode.
    Control–C exits only in terminal mode.

    Login agent
      -menu [show|hide]   Print or change the menu bar preference.
      -track-focus        Print or change macOS focus tracking.
      -reload             Check and reload bindings in place.
      -restart            Check bindings and restart the login listener.
      -pause              Pass shortcuts through until resumed or restarted.
      -resume             Resume handling shortcuts.
      -status             Show the listener state.
      -config-path        Print the agent’s config path or the shell default.
      -check-agent PLIST  Validate the agent and its bindings without starting.

    Config search
      Look for winch/hotkeys.conf in $XDG_CONFIG_HOME (default ~/.config),
      then in each directory in $XDG_CONFIG_DIRS (default /etc/xdg).

    Example binding
      ctrl + alt - 1 : winch snap left -cycle
    """

@MainActor
func run(arguments: [String]) throws {
    if WinchVersion.printInfo(for: "winch-hotkey", arguments: arguments, help: usage) { return }
    switch arguments {
    case ["-watch"]: return try HotkeyWatch.run()
    case ["-watch-cli"]: return try HotkeyWatch.runInTerminal()
    case ["-menu"]: return print(try WinchPreferences.forAgent().enabled(.menubar) ? "show" : "hide")
    case ["-menu", "show"], ["-menu", "hide"]:
        return try WinchPreferences.forAgent().set(.menubar, to: arguments[1] == "show")
    case ["-track-focus"]: return print(try WinchPreferences.forAgent().enabled(.trackFocus) ? "on" : "off")
    case ["-track-focus", "on"], ["-track-focus", "off"]:
        return try WinchPreferences.forAgent().set(.trackFocus, to: arguments[1] == "on")
    case ["-restart"]: return try HotkeyAgent.reload(restart: true)
    case ["-reload"]: return try HotkeyAgent.reload()
    case ["-pause"]: return try HotkeyAgent.setPaused(true)
    case ["-resume"]: return try HotkeyAgent.setPaused(false)
    case ["-status"]: return print(try HotkeyAgent.status().rawValue)
    case ["-config-path"]: return print(try HotkeyAgent.configPath())
    case let args where args.count == 2 && args[0] == "-check-agent":
        let config = try HotkeyAgent.validate(URL(fileURLWithPath: args[1]))
        return print("\(config.file.path): \(config.bindings.count) bindings")
    default: break
    }

    var configPath: String?
    var editor: String?
    var check = false
    var arguments = arguments.makeIterator()
    while let argument = arguments.next() {
        switch argument {
        case "-config":
            guard configPath == nil, let path = arguments.next(), !path.isEmpty, !path.hasPrefix("-") else {
                throw HotkeyError("Expected one file path after -config. See -help.")
            }
            configPath = path
        case "-edit", "-edit-cli":
            guard editor == nil else { throw HotkeyError("Choose only one editor.") }
            editor = argument
        case "-check":
            check = true
        case let path where check && configPath == nil && !path.isEmpty && !path.hasPrefix("-"):
            configPath = path
        default:
            throw HotkeyError("Unknown argument '\(argument)'. See -help.")
        }
    }

    if let editor {
        guard !check else { throw HotkeyError("Run -check separately from the editor.") }
        let file = URL(fileURLWithPath: try configPath ?? HotkeyAgent.configPath(forEditing: true))
        if editor == "-edit-cli" { try ShortcutFile.editInTerminal(file) }
        try ShortcutEditor.run(file)
        return
    }

    let marker = check ? nil : ProcessInfo.processInfo.environment["WINCH_READY_FILE"]
    let logTimer = marker == nil ? nil : HotkeyLog.start()
    defer { logTimer?.cancel() }
    let menu = marker.map { HotkeyMenu(marker: $0, configPath: configPath) }
    var session = HotkeySession(marker: marker)
    if let menu { session.pause = { menu.wait() } }
    try session.run(
        snapshot: { HotkeyConfiguration.snapshot(explicitPath: configPath) },
        listen: { config in
            if check {
                print("\(config.file.path): \(config.bindings.count) bindings")
                return
            }
            let listener = HotkeyListener(bindings: config.bindings)
            if let menu {
                try listener.run(onInterrupt: { menu.interrupt() }) { menu.run(listener) }
            } else {
                try listener.run {
                    do {
                        try listener.setTracking(WinchPreferences(environment: ProcessInfo.processInfo.environment).enabled(.trackFocus))
                    } catch { reportHotkeyError(error.localizedDescription) }
                    CFRunLoopRun()
                }
            }
        })
}

do {
    try run(arguments: Array(CommandLine.arguments.dropFirst()))
} catch {
    reportHotkeyError(error.localizedDescription)
    exit(1)
}
