import Darwin
import Foundation
import WinchVersion

let usage = """
    Usage: winch-hotkey [-config PATH] [-check]
           winch-hotkey -reload | -status | -config-path | -check-agent PLIST
           winch-hotkey -version | -help

    Run the global hotkey listener in the current macOS desktop session.
    The config uses '[modifier + modifier -] key : shell command' bindings.

      -config PATH  Read this file instead of searching XDG config directories.
      -check        Check the bindings and shell syntax without starting the listener.
      -reload       Check the login agent’s bindings and restart it.
      -status       Print the login listener state (unloaded, stopped, starting, waiting-config,
                    waiting-validator, waiting-permission or active).
      -config-path  Print the login agent’s config path or the shell’s default when no agent exists.
      -check-agent PLIST  Validate a login agent and its bindings without starting it.
      -help         Show this usage information.

    Config search: $XDG_CONFIG_HOME/winch/hotkeys.conf (default ~/.config),
    then winch/hotkeys.conf in each $XDG_CONFIG_DIRS directory (default /etc/xdg).
    """

func run(arguments: [String]) throws {
    if arguments == ["-version"] {
        print(WinchVersion.banner("winch-hotkey"))
        return
    }
    if arguments == ["-help"] {
        print(WinchVersion.banner("winch-hotkey"))
        print(usage)
        return
    }

    switch arguments {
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
    var check = false
    var arguments = arguments.makeIterator()
    while let argument = arguments.next() {
        switch argument {
        case "-config":
            guard configPath == nil, let path = arguments.next(), !path.isEmpty, !path.hasPrefix("-") else {
                throw HotkeyError("Expected one file path after -config. See -help.")
            }
            configPath = path
        case "-check":
            check = true
        default:
            throw HotkeyError("Unknown argument '\(argument)'. See -help.")
        }
    }

    let marker = check ? nil : ProcessInfo.processInfo.environment["WINCH_READY_FILE"]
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
    FileHandle.standardError.write(Data("winch-hotkey: \(error.localizedDescription)\n".utf8))
    exit(1)
}
