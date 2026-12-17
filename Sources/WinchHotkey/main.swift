import Darwin
import Foundation

let usage = """
    Usage: winch-hotkey [-config PATH] [-check]
           winch-hotkey -help

    Run the global hotkey listener in the current macOS desktop session.
    The config uses '[modifier + modifier -] key : shell command' bindings.

      -config PATH  Read this file instead of searching XDG config directories.
      -check        Check the config without requesting permissions or running the listener.
      -help         Show this usage information.

    Config search: $XDG_CONFIG_HOME/winch/hotkeys.conf (default ~/.config),
    then winch/hotkeys.conf in each $XDG_CONFIG_DIRS directory (default /etc/xdg).
    """

func run(arguments: [String]) throws {
    if arguments == ["-help"] {
        print(usage)
        return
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

    let config = try HotkeyConfiguration.load(explicitPath: configPath)
    if check {
        print("\(config.file.path): \(config.bindings.count) bindings")
        return
    }
    guard !config.bindings.isEmpty else {
        throw HotkeyError("\(config.file.path): Add at least one key binding before starting the listener.")
    }
    try HotkeyListener(bindings: config.bindings).run()
}

do {
    try run(arguments: Array(CommandLine.arguments.dropFirst()))
} catch {
    FileHandle.standardError.write(Data("winch-hotkey: \(error.localizedDescription)\n".utf8))
    exit(1)
}
