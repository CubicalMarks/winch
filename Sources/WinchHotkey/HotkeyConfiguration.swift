import Carbon
import CoreGraphics
import CryptoKit
import Foundation

struct Hotkey: Hashable {
    let keyCode: CGKeyCode
    let modifiers: CGEventFlags

    static let modifierMask: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift, .maskSecondaryFn]

    func hash(into hasher: inout Hasher) {
        hasher.combine(keyCode)
        hasher.combine(modifiers.rawValue)
    }

    init?(description: String) {
        let parts = description.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard let key = parts.last?.trimmingCharacters(in: .whitespaces).lowercased(),
            let keyCode = Self.keyCodes[key].map(CGKeyCode.init) ?? Self.hexKeyCode(key)
        else { return nil }

        var modifiers: CGEventFlags = []
        if parts.count == 2 {
            for name in parts[0].split(separator: "+", omittingEmptySubsequences: false) {
                guard let modifier = Self.modifiers[name.trimmingCharacters(in: .whitespaces).lowercased()],
                    !modifiers.contains(modifier)
                else { return nil }
                modifiers.insert(modifier)
            }
        }
        self.init(keyCode: keyCode, modifiers: modifiers)
    }

    init(keyCode: CGKeyCode, modifiers: CGEventFlags) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection(Self.modifierMask)
    }

    var hexCode: String { String(format: "0x%02X", keyCode) }

    var keyName: String { Self.keyCodes.first { $0.value == Int(keyCode) }?.key ?? hexCode }

    static func modifierNames(_ flags: CGEventFlags) -> [String] {
        ["fn", "ctrl", "alt", "shift", "cmd"].filter { name in
            guard let flag = modifiers[name] else { return false }
            return flags.contains(flag)
        }
    }

    var binding: String {
        let names = Self.modifierNames(modifiers)
        return names.isEmpty ? keyName : names.joined(separator: " + ") + " - " + keyName
    }

    private static func hexKeyCode(_ key: String) -> CGKeyCode? {
        guard key.hasPrefix("0x") else { return nil }
        return CGKeyCode(key.dropFirst(2), radix: 16)
    }

    private static let modifiers: [String: CGEventFlags] = [
        "cmd": .maskCommand, "command": .maskCommand,
        "alt": .maskAlternate, "option": .maskAlternate,
        "ctrl": .maskControl, "control": .maskControl,
        "shift": .maskShift, "fn": .maskSecondaryFn,
    ]

    private static let keyCodes: [String: Int] = [
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E,
        "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J,
        "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O,
        "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
        "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
        "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
        "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
        "f1": kVK_F1, "f2": kVK_F2, "f3": kVK_F3, "f4": kVK_F4, "f5": kVK_F5,
        "f6": kVK_F6, "f7": kVK_F7, "f8": kVK_F8, "f9": kVK_F9, "f10": kVK_F10,
        "f11": kVK_F11, "f12": kVK_F12, "f13": kVK_F13, "f14": kVK_F14, "f15": kVK_F15,
        "f16": kVK_F16, "f17": kVK_F17, "f18": kVK_F18, "f19": kVK_F19, "f20": kVK_F20,
        "left": kVK_LeftArrow, "right": kVK_RightArrow, "up": kVK_UpArrow, "down": kVK_DownArrow,
        "return": kVK_Return, "tab": kVK_Tab, "space": kVK_Space, "escape": kVK_Escape,
        "backspace": kVK_Delete, "delete": kVK_ForwardDelete, "home": kVK_Home, "end": kVK_End,
        "pageup": kVK_PageUp, "pagedown": kVK_PageDown, "insert": kVK_Help,
        "minus": kVK_ANSI_Minus, "equal": kVK_ANSI_Equal, "comma": kVK_ANSI_Comma, "period": kVK_ANSI_Period,
        "semicolon": kVK_ANSI_Semicolon, "quote": kVK_ANSI_Quote, "slash": kVK_ANSI_Slash,
        "backslash": kVK_ANSI_Backslash, "grave": kVK_ANSI_Grave,
        "leftbracket": kVK_ANSI_LeftBracket, "rightbracket": kVK_ANSI_RightBracket,
    ]
}

struct HotkeyError: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}

struct ShellValidatorUnavailable: LocalizedError {
    let errorDescription: String?

    init(_ location: String, _ detail: String) {
        errorDescription = "\(location): Could not validate shell command: \(detail)"
    }
}

struct HotkeyConfiguration {
    static let shell = URL(fileURLWithPath: "/bin/sh")
    let file: URL
    let revision: Data
    let bindings: [Hotkey: String]

    static func configHome(environment: [String: String], home: String) -> String {
        environment["XDG_CONFIG_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? home + "/.config"
    }

    static func candidates(environment: [String: String], home: String) -> [URL] {
        let configHome = configHome(environment: environment, home: home)
        let configDirs = environment["XDG_CONFIG_DIRS"].flatMap { $0.isEmpty ? nil : $0 } ?? "/etc/xdg"
        let directories = [configHome] + configDirs.split(separator: ":").filter { $0.hasPrefix("/") }.map(String.init)
        return directories.map {
            URL(fileURLWithPath: $0, isDirectory: true).appending(path: "winch/hotkeys.conf", directoryHint: .notDirectory)
        }
    }

    static func load(
        explicitPath: String?, expectedRevision: Data? = nil, environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> Self {
        let config = try snapshot(explicitPath: explicitPath, environment: environment).validated()
        if let expectedRevision, config.revision != expectedRevision {
            throw HotkeyError("Shortcut configuration differs from the reload request. Check the file or restart the listener.")
        }
        return config
    }

    // Compare the bytes we actually parsed, including across atomic editor saves.
    struct Snapshot: Equatable {
        let file: URL
        let data: Data?

        func validated(using validator: URL = HotkeyConfiguration.shell) throws -> HotkeyConfiguration {
            guard let data else { throw HotkeyError("No readable config file found. Create \(file.path) or specify one with -config.") }
            guard let source = String(data: data, encoding: .utf8) else {
                throw HotkeyError("\(file.path): Config must be valid UTF-8.")
            }
            return try HotkeyConfiguration(file: file, source: source, validator: validator)
        }
    }

    static func snapshot(explicitPath: String?, environment: [String: String] = ProcessInfo.processInfo.environment) -> Snapshot {
        if let explicitPath {
            let file = URL(fileURLWithPath: explicitPath)
            return Snapshot(file: file, data: try? Data(contentsOf: file))
        }
        let (file, data) = lookup(environment: environment)
        return Snapshot(file: file, data: data)
    }

    // Setup can open a malformed file for repair or offer to create a missing one.
    static func lookup(environment: [String: String]) -> (file: URL, data: Data?) {
        let home =
            environment["HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil }
            ?? FileManager.default.homeDirectoryForCurrentUser.path
        let files = candidates(environment: environment, home: home)
        for file in files {
            let target = file.resolvingSymlinksInPath()
            guard (try? target.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                let data = try? Data(contentsOf: target)
            else { continue }
            return (file, data)
        }
        return (files[0], nil)
    }

    init(file: URL, source: String, validator: URL = HotkeyConfiguration.shell) throws {
        self.file = file
        // Identify the exact file and contents without broadcasting shortcuts.
        revision = Data(SHA256.hash(data: Data((file.resolvingSymlinksInPath().path + "\0" + source).utf8)))
        var bindings: [Hotkey: String] = [:]
        var lineNumbers: [Hotkey: Int] = [:]
        for (index, line) in source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.isEmpty || text.hasPrefix("#") { continue }

            let location = "\(file.path):\(index + 1)"
            let parts = text.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { throw HotkeyError("\(location): Expected a key binding followed by ':' and a command.") }
            guard let hotkey = Hotkey(description: String(parts[0])) else {
                throw HotkeyError("\(location): Invalid key binding '\(parts[0].trimmingCharacters(in: .whitespaces))'.")
            }

            let command = parts[1].trimmingCharacters(in: .whitespaces)
            guard !command.isEmpty, !command.utf8.contains(0) else {
                throw HotkeyError("\(location): Expected a nonempty shell command without NUL bytes.")
            }
            if let original = lineNumbers[hotkey] {
                throw HotkeyError("\(location): Duplicate key binding (first declared on line \(original)).")
            }
            try Self.validateShellCommand(command, at: location, using: validator)
            bindings[hotkey] = command
            lineNumbers[hotkey] = index + 1
        }
        self.bindings = bindings
    }

    private static func validateShellCommand(_ command: String, at location: String, using validator: URL) throws {
        let shell = Process()
        let diagnostics = Pipe()
        shell.executableURL = validator
        shell.arguments = ["-n", "-c", command]
        shell.standardInput = FileHandle.nullDevice
        shell.standardOutput = FileHandle.nullDevice
        shell.standardError = diagnostics
        do {
            try shell.run()
        } catch {
            throw ShellValidatorUnavailable(location, error.localizedDescription)
        }
        let output = diagnostics.fileHandleForReading.readDataToEndOfFile()
        shell.waitUntilExit()
        guard shell.terminationReason == .exit else {
            throw ShellValidatorUnavailable(location, "Validator stopped by signal \(shell.terminationStatus).")
        }
        guard shell.terminationStatus == 0 else {
            let detail = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw HotkeyError(detail.isEmpty ? "\(location): Invalid shell command." : "\(location): \(detail)")
        }
    }
}
