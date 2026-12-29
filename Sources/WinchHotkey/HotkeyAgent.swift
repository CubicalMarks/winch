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

    static func settings(for file: URL) throws -> (plist: [String: Any], environment: [String: String]) {
        guard let data = try? Data(contentsOf: file),
            let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            plist["Label"] as? String == label
        else {
            throw HotkeyError("No Winch login agent found. For a foreground listener, stop it with Control-C and run it again.")
        }
        guard let environment = (plist["EnvironmentVariables"] ?? [:]) as? [String: String] else {
            throw HotkeyError("Check the environment in \(file.path).")
        }
        return (plist, environment)
    }

    // Editing, installation and reload must all use the job's settings.
    static func configPath(for file: URL, forEditing: Bool = false) throws -> String {
        let (plist, environment) = try settings(for: file)
        guard let arguments = (plist["ProgramArguments"] ?? []) as? [String],
            let executable = Bundle.main.executableURL
        else { throw HotkeyError("Check the shortcut arguments and environment in \(file.path).") }
        guard let program = plist["Program"] as? String ?? arguments.first,
            URL(fileURLWithPath: program).resolvingSymlinksInPath() == executable.resolvingSymlinksInPath()
                || (forEditing && URL(fileURLWithPath: program).lastPathComponent == "winch-hotkey")
        else { throw HotkeyError("The login agent uses a different executable. Run -reload with that copy of winch-hotkey.") }

        let workingDirectory = URL(fileURLWithPath: plist["WorkingDirectory"] as? String ?? "/", isDirectory: true)
        let options = Array(arguments.dropFirst())
        switch options {
        case []:
            let settings = try configEnvironment(environment)
            return HotkeyConfiguration.lookup(environment: settings).file.path
        case let args where args.count == 2 && args[0] == "-config" && !args[1].isEmpty && !args[1].hasPrefix("-"):
            let path = URL(fileURLWithPath: args[1], relativeTo: workingDirectory)
            return path.path
        default:
            throw HotkeyError("Check the shortcut arguments in the login agent. Expected only an optional -config PATH.")
        }
    }

    static func configEnvironment(_ environment: [String: String]) throws -> [String: String] {
        var settings = ["HOME": home]
        for key in ["HOME", "XDG_CONFIG_HOME", "XDG_CONFIG_DIRS"] {
            if let value = environment[key] {
                settings[key] = value
            } else if let value = try launchctl(["getenv", key]), !value.isEmpty {
                settings[key] = value
            }
        }
        return settings
    }

    static func validate(_ file: URL) throws -> HotkeyConfiguration {
        let config = try HotkeyConfiguration.load(explicitPath: configPath(for: file))
        guard !config.bindings.isEmpty else { throw HotkeyError("Add at least one key binding before reloading.") }
        return config
    }

    static let reloadRequested = Notification.Name(label + ".reload")
    static let pauseRequested = Notification.Name(label + ".pause")
    static let reply = Notification.Name(label + ".reply")

    static func respond(to request: String?, applied: Bool) {
        guard let request else { return }
        DistributedNotificationCenter.default().postNotificationName(
            reply, object: request, userInfo: ["applied": applied], deliverImmediately: true)
    }

    // CLI callers can wait on their run loop. The editor observes the same reply asynchronously.
    private final class Response: NSObject {
        var applied: Bool?
        @objc func receive(_ note: Notification) { applied = note.userInfo?["applied"] as? Bool }
    }

    private static func request(
        _ name: Notification.Name, paused: Bool? = nil, revision: Data? = nil, onRequest: ((String?) -> Void)? = nil
    ) throws {
        let center = DistributedNotificationCenter.default()
        let id = UUID().uuidString
        let response = Response()
        if let onRequest {
            onRequest(id)
        } else {
            center.addObserver(
                response, selector: #selector(Response.receive), name: reply, object: id, suspensionBehavior: .deliverImmediately)
        }
        defer { center.removeObserver(response) }
        var info: [String: Any] = ["request": id]
        info["paused"] = paused
        info["revision"] = revision
        center.postNotificationName(name, object: home, userInfo: info, deliverImmediately: true)
        guard onRequest == nil else { return }
        let deadline = Date(timeIntervalSinceNow: 5)
        while response.applied == nil && Date() < deadline {
            RunLoop.current.run(mode: .default, before: deadline)
        }
        let action = paused == nil ? "Reload" : "Shortcut change"
        guard let applied = response.applied else { throw HotkeyError("\(action) unconfirmed. No reply from the listener.") }
        guard applied else { throw HotkeyError("\(action) failed. Check the listener log.") }
    }

    static func setPaused(_ paused: Bool) throws {
        guard [.active, .paused].contains(try status(acceptLegacy: false)) else {
            throw HotkeyError("No compatible listener is running. Check startup in Winch.app.")
        }
        try request(pauseRequested, paused: paused)
        print(paused ? "Shortcuts paused." : "Shortcuts resumed.")
    }

    static func reload(validated: HotkeyConfiguration? = nil, restart: Bool = false, onRequest: ((String?) -> Void)? = nil) throws {
        let config = try validated ?? validate(file)
        if !restart, [.active, .paused].contains(try status(acceptLegacy: false)) {
            try request(reloadRequested, revision: config.revision, onRequest: onRequest)
            if onRequest == nil { print("Reloaded \(config.bindings.count) shortcuts.") }
            return
        }
        guard try launchctl(["kickstart", "-k", "gui/\(getuid())/\(label)"]) != nil else {
            throw HotkeyError("Could not restart the login agent. Check that it is registered with launchd.")
        }
        onRequest?(nil)
        print("Restart requested for winch-hotkey (\(config.bindings.count) bindings).")
    }

    enum Status: String {
        case unloaded, stopped, starting, active, paused
        case waitingForConfig = "waiting-config"
        case waitingForValidator = "waiting-validator"
        case waitingForPermission = "waiting-permission"
    }

    static func status(acceptLegacy: Bool = true) throws -> Status {
        guard let listing = try launchctl(["list"]) else { throw HotkeyError("Could not query launchd.") }
        return status(listing: listing) { pid in
            let job = try? settings(for: file)
            let directory = URL(fileURLWithPath: job?.plist["WorkingDirectory"] as? String ?? "/", isDirectory: true)
            let marker = job?.environment["WINCH_READY_FILE"] ?? "\(home)/.local/state/winch/listener.pid"
            let ready = try? String(contentsOf: URL(fileURLWithPath: marker, relativeTo: directory), encoding: .utf8)
            return listenerStatus(pid: pid, marker: ready, acceptLegacy: acceptLegacy)
        }
    }

    static func listenerStatus(pid: pid_t, marker: String?, acceptLegacy: Bool = true) -> Status {
        let value = marker?.trimmingCharacters(in: .newlines)
        for state in [Status.active, .paused, .waitingForConfig, .waitingForValidator, .waitingForPermission] {
            if value == "\(pid) \(state.rawValue)" { return state }
        }
        // Older listeners reported a bare PID or only a tap. They need a restart.
        guard acceptLegacy else { return .starting }
        return value == String(pid) || hasKeyboardTap(pid: pid) ? .active : .starting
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
