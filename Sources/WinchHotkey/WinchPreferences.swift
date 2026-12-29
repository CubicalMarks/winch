import Foundation

struct WinchPreferences {
    static let changed = Notification.Name(HotkeyAgent.label + ".preferencesChanged")
    let file: URL

    init(environment: [String: String]) {
        let home = environment["HOME"] ?? HotkeyAgent.home
        let directory = HotkeyConfiguration.configHome(environment: environment, home: home)
        file = URL(fileURLWithPath: directory).appending(path: "winch/winch.conf")
    }

    // Terminal and launchd need not share an XDG_CONFIG_HOME.
    static func forAgent() throws -> Self {
        guard FileManager.default.fileExists(atPath: HotkeyAgent.file.path) else {
            return Self(environment: ProcessInfo.processInfo.environment)
        }
        let settings = try HotkeyAgent.settings(for: HotkeyAgent.file)
        return Self(environment: try HotkeyAgent.configEnvironment(settings.environment))
    }

    private func source() throws -> String {
        do {
            return try String(contentsOf: file, encoding: .utf8)
        } catch CocoaError.fileReadNoSuchFile {
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: file.path)) != nil {
                throw HotkeyError("Repair the broken link at \(file.path).")
            }
            return ""
        }
    }

    private var setting: Regex<(Substring, Substring)> { /(?m)^\h*menubar\h*=\h*([^#\r\n]*)/ }

    func visible() throws -> Bool {
        guard let line = try source().matches(of: setting).last else { return false }
        let value = line.output.1.trimmingCharacters(in: .whitespaces)
        guard let enabled = Bool(value) else { throw HotkeyError("Expected menubar = true or false in \(file.path).") }
        return enabled
    }

    func setVisible(_ enabled: Bool) throws {
        var text = try source()
        let entry = "menubar = \(enabled)"
        if let match = text.matches(of: setting).last {
            text.replaceSubrange(match.range, with: entry + (text[match.range.upperBound...].hasPrefix("#") ? " " : ""))
        } else {
            if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
            text += entry + "\n"
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file.resolvingSymlinksInPath(), atomically: true, encoding: .utf8)
        DistributedNotificationCenter.default().postNotificationName(
            Self.changed, object: HotkeyAgent.home, userInfo: nil, deliverImmediately: true)
    }
}
