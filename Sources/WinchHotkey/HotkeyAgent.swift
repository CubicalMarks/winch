import CoreGraphics
import Foundation

enum HotkeyAgent {
    static let label = "io.github.cubicalmarks.winch-hotkey"

    static var home: String {
        ProcessInfo.processInfo.environment["HOME"] ?? FileManager.default.homeDirectoryForCurrentUser.path
    }

    static var file: URL {
        URL(fileURLWithPath: home).appending(path: "Library/LaunchAgents/\(label).plist")
    }

    static func configPath(forEditing: Bool = false) throws -> String {
        if FileManager.default.fileExists(atPath: file.path) {
            return try configPath(for: file, forEditing: forEditing)
        }
        return HotkeyConfiguration.lookup(environment: ProcessInfo.processInfo.environment).file.path
    }

    // Editing, installation and reload must all use the job's settings.
    static func configPath(for file: URL, forEditing: Bool = false) throws -> String {
        guard let data = try? Data(contentsOf: file),
            let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            plist["Label"] as? String == label,
            let executable = Bundle.main.executableURL
        else {
            throw HotkeyError("No Winch login agent found. For a foreground listener, stop it with Control-C and run it again.")
        }
        guard let arguments = (plist["ProgramArguments"] ?? []) as? [String],
            let environment = (plist["EnvironmentVariables"] ?? [:]) as? [String: String]
        else { throw HotkeyError("Check the shortcut arguments and environment in \(file.path).") }
        guard let program = plist["Program"] as? String ?? arguments.first,
            URL(fileURLWithPath: program).resolvingSymlinksInPath() == executable.resolvingSymlinksInPath()
                || (forEditing && URL(fileURLWithPath: program).lastPathComponent == "winch-hotkey")
        else { throw HotkeyError("The login agent uses a different executable. Run -reload with that copy of winch-hotkey.") }

        let workingDirectory = URL(fileURLWithPath: plist["WorkingDirectory"] as? String ?? "/", isDirectory: true)
        let options = Array(arguments.dropFirst())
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
            return HotkeyConfiguration.lookup(environment: settings).file.path
        case let args where args.count == 2 && args[0] == "-config" && !args[1].isEmpty && !args[1].hasPrefix("-"):
            let path = URL(fileURLWithPath: args[1], relativeTo: workingDirectory)
            return path.path
        default:
            throw HotkeyError("Check the shortcut arguments in the login agent. Expected only an optional -config PATH.")
        }
    }

    static func validate(_ file: URL) throws -> HotkeyConfiguration {
        let config = try HotkeyConfiguration.load(explicitPath: configPath(for: file))
        guard !config.bindings.isEmpty else { throw HotkeyError("Add at least one key binding before reloading.") }
        return config
    }

    static func reload() throws {
        let config = try validate(file)
        guard try launchctl(["kickstart", "-k", "gui/\(getuid())/\(label)"]) != nil else {
            throw HotkeyError("Could not restart the login agent. Check that it is registered with launchd.")
        }
        print("Restart requested for winch-hotkey (\(config.bindings.count) bindings).")
    }

    enum Status: String {
        case unloaded, stopped, starting, active
        case waitingForConfig = "waiting-config"
        case waitingForValidator = "waiting-validator"
        case waitingForPermission = "waiting-permission"
    }

    static func status() throws -> Status {
        guard let listing = try launchctl(["list"]) else { throw HotkeyError("Could not query launchd.") }
        return status(listing: listing) { pid in
            let marker = "\(home)/.local/state/winch/listener.pid"
            let ready = try? String(contentsOfFile: marker, encoding: .utf8)
            return listenerStatus(pid: pid, marker: ready)
        }
    }

    static func listenerStatus(pid: pid_t, marker: String?) -> Status {
        let value = marker?.trimmingCharacters(in: .newlines)
        if value == String(pid) { return .active }
        for state in [Status.waitingForConfig, .waitingForValidator, .waitingForPermission] {
            if value == "\(pid) \(state.rawValue)" { return state }
        }
        return hasKeyboardTap(pid: pid) ? .active : .starting
    }

    static func status(listing: String, state: (pid_t) -> Status) -> Status {
        // launchctl list has three columns: PID, last exit status, label.
        for line in listing.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count == 3, fields[2] == label else { continue }
            guard let pid = pid_t(fields[0]), pid > 0 else { return .stopped }
            return state(pid)
        }
        return .unloaded
    }

    // Setup can verify a live event tap even if the agent couldn't write its PID file.
    // This reads tap metadata only. It never creates a tap or requests input access.
    private static func hasKeyboardTap(pid: pid_t) -> Bool {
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
