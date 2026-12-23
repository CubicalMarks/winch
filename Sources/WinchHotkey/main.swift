import Darwin
import Foundation
import WinchVersion

let usage = """
    Usage: winch-hotkey [-config PATH] [-check]
           winch-hotkey (-edit | -edit-cli) [-config PATH]
           winch-hotkey -watch | -watch-cli
           winch-hotkey -reload | -status | -config-path | -check-agent PLIST
           winch-hotkey -help | -version

    Listener
      -config PATH        Read bindings from PATH instead of searching.
      -check              Validate bindings and shell syntax without starting.
      -edit               Open or focus the graphical editor for this config.
      -edit-cli           Edit shortcuts with $EDITOR, $VISUAL or vi.
      -watch              Test shortcuts in the key inspector.
      -watch-cli          Test shortcuts in the foreground terminal.

    Editors use the agent config or shell default unless given -config PATH.
    Both watch modes intercept shortcuts. Escape exits either mode.
    Control–C exits only in terminal mode.

    Login agent
      -reload             Check bindings and restart the listener.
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
    if arguments == ["-version"] {
        print(WinchVersion.banner("winch-hotkey"))
        return
    }
    if arguments == ["-help"] || arguments == ["--help"] || arguments == ["-h"] {
        print(WinchVersion.banner("winch-hotkey"))
        print(usage)
        return
    }

    switch arguments {
    case ["-watch"]:
        try HotkeyWatch.run()
        return
    case ["-watch-cli"]:
        try HotkeyWatch.runInTerminal()
        return
    case ["-reload"]:
        try HotkeyAgent.reload()
        return
    case ["-status"]:
        print(try HotkeyAgent.status().rawValue)
        return
    case ["-config-path"]:
        print(try HotkeyAgent.configPath())
        return
    case let args where args.count == 2 && args[0] == "-check-agent":
        let config = try HotkeyAgent.validate(URL(fileURLWithPath: args[1]))
        print("\(config.file.path): \(config.bindings.count) bindings")
        return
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
    try HotkeySession(marker: marker).run(
        snapshot: { HotkeyConfiguration.snapshot(explicitPath: configPath) },
        listen: { config in
            if check {
                print("\(config.file.path): \(config.bindings.count) bindings")
                return
            }
            try HotkeyListener(bindings: config.bindings).run()
        })
}

do {
    try run(arguments: Array(CommandLine.arguments.dropFirst()))
} catch {
    reportHotkeyError(error.localizedDescription)
    exit(1)
}
