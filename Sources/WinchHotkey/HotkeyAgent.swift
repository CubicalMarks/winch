import Foundation

enum HotkeyAgent {
    static let label = "io.github.cubicalmarks.winch-hotkey"

    // Recheck the agent's config, which can differ from the invoking shell's.
    static func reload() throws {
        let home = ProcessInfo.processInfo.environment["HOME"] ?? FileManager.default.homeDirectoryForCurrentUser.path
        let file = URL(fileURLWithPath: home).appending(path: "Library/LaunchAgents/\(label).plist")
        guard let data = try? Data(contentsOf: file),
            let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            plist["Label"] as? String == label,
            let executable = Bundle.main.executableURL
        else {
            throw HotkeyError("No Winch login agent found. For a foreground listener, stop it with Control-C and run it again.")
        }
        let arguments = plist["ProgramArguments"] as? [String] ?? []
        guard let program = plist["Program"] as? String ?? arguments.first,
            URL(fileURLWithPath: program).resolvingSymlinksInPath() == executable.resolvingSymlinksInPath()
        else { throw HotkeyError("The login agent uses a different executable. Run -reload with that copy of winch-hotkey.") }

        let environment = plist["EnvironmentVariables"] as? [String: String] ?? [:]
        let workingDirectory = URL(fileURLWithPath: plist["WorkingDirectory"] as? String ?? "/", isDirectory: true)
        let options = Array(arguments.dropFirst())
        let config: HotkeyConfiguration
        switch options {
        case []:
            var settings = ["HOME": home]
            for key in ["HOME", "XDG_CONFIG_HOME", "XDG_CONFIG_DIRS"] {
                if let value = environment[key] {
                    settings[key] = value
                } else if let value = try launchctl(["getenv", key]), !value.isEmpty {
                    settings[key] = value
                }
            }
            config = try HotkeyConfiguration.load(explicitPath: nil, environment: settings)
        case let args where args.count == 2 && args[0] == "-config" && !args[1].isEmpty && !args[1].hasPrefix("-"):
            let path = URL(fileURLWithPath: args[1], relativeTo: workingDirectory)
            config = try HotkeyConfiguration.load(explicitPath: path.path)
        default:
            throw HotkeyError("Invalid login agent arguments. Expected only an optional -config PATH.")
        }
        guard !config.bindings.isEmpty else { throw HotkeyError("Add at least one key binding before reloading.") }

        guard try launchctl(["kickstart", "-k", "gui/\(getuid())/\(label)"]) != nil else {
            throw HotkeyError("Could not restart the login agent. Check that it is registered with launchd.")
        }
        print("Restart requested for winch-hotkey (\(config.bindings.count) bindings).")
    }

    private static func launchctl(_ arguments: [String]) throws -> String? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        task.arguments = ["launchctl"] + arguments
        let output = Pipe()
        task.standardOutput = output
        try task.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }
}
