import Foundation

struct ShortcutFile {
    let file: URL
    private let target: URL
    private var original: Data?
    var lines: [Line] = []

    struct Line: Identifiable {
        let id: UUID
        var ending: String
        private let raw: String
        let disabled: Bool
        let body: String
        let shortcut: String
        let command: String
        let key: Hotkey?
        let action: ShortcutAction

        // Parse on load or replacement. Scrolling and conflict checks only read the results.
        init(text: String, ending: String, id: UUID = UUID()) {
            self.id = id
            self.ending = ending
            raw = text
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            disabled = trimmed.hasPrefix("#")
            body = disabled ? trimmed.dropFirst().trimmingCharacters(in: .whitespaces) : trimmed
            let colon = body.firstIndex(of: ":") ?? body.endIndex
            shortcut = body[..<colon].trimmingCharacters(in: .whitespaces)
            command = body[colon...].dropFirst().trimmingCharacters(in: .whitespaces)
            key = Hotkey(description: shortcut)
            action = ShortcutAction(command: command)
        }

        var text: String {
            get { raw }
            set { self = Self(text: newValue, ending: ending, id: id) }
        }

        var visible: Bool { disabled ? key != nil && !command.isEmpty : !body.isEmpty }

        mutating func toggle() {
            if disabled {
                guard let hash = text.firstIndex(of: "#") else { return }
                var uncommented = text
                uncommented.remove(at: hash)
                if uncommented[hash...].first == " " { uncommented.remove(at: hash) }
                text = uncommented
            } else {
                text = "# " + text
            }
        }
    }

    static func resolvedTarget(_ file: URL) -> URL {
        // Foundation leaves the whole path unresolved if any component is missing.
        // Resolve the existing prefix so the first save doesn't change the editor's identity.
        var prefix = file
        var missing: [String] = []
        while !FileManager.default.fileExists(atPath: prefix.path) {
            let parent = prefix.deletingLastPathComponent()
            guard parent.path != prefix.path else { break }
            missing.append(prefix.lastPathComponent)
            prefix = parent
        }
        return missing.reversed().reduce(prefix.resolvingSymlinksInPath()) { $0.appending(component: $1) }
    }

    private static func read(_ file: URL) throws -> Data? {
        do {
            return try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            // A dangling link can survive resolvingSymlinksInPath(). An atomic save would replace it.
            if let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: file.path) {
                throw HotkeyError("The shortcut file at \(file.path) links to a missing target (\(destination)). Repair the link first.")
            }
            return nil
        }
    }

    init(_ file: URL) throws {
        self.file = file
        target = Self.resolvedTarget(file)
        original = try Self.read(target)
        guard let source = String(data: original ?? Data(), encoding: .utf8) else { throw HotkeyError("Expected UTF-8 in \(file.path).") }
        var start = source.startIndex
        for i in source.indices where source[i].isNewline {
            lines.append(Line(text: String(source[start..<i]), ending: String(source[i])))
            start = source.index(after: i)
        }
        if start < source.endIndex { lines.append(Line(text: String(source[start...]), ending: "")) }
    }

    var source: String { lines.map { $0.text + $0.ending }.joined() }
    var changed: Bool { Data(source.utf8) != (original ?? Data()) }

    mutating func append(_ text: String) {
        let newline = lines.first(where: { !$0.ending.isEmpty })?.ending ?? "\n"
        if let last = lines.indices.last, lines[last].ending.isEmpty { lines[last].ending = newline }
        lines.append(Line(text: text, ending: newline))
    }

    func conflict(for key: Hotkey, excluding id: UUID?) -> Int? {
        lines.firstIndex { $0.id != id && !$0.disabled && $0.key == key }
    }

    mutating func setEnabled(_ enabled: Bool, id: UUID, replacing other: UUID? = nil) throws {
        guard let index = lines.firstIndex(where: { $0.id == id }), lines[index].disabled == enabled else { return }
        if enabled, let key = lines[index].key {
            _ = try HotkeyConfiguration(file: file, source: lines[index].body)
            if let conflict = conflict(for: key, excluding: id) {
                guard lines[conflict].id == other else { throw HotkeyError("Already assigned on line \(conflict + 1).") }
                lines[conflict].toggle()
            }
        }
        lines[index].toggle()
    }

    @discardableResult
    mutating func save() throws -> HotkeyConfiguration {
        let source = source
        let config = try HotkeyConfiguration(file: file, source: source)
        guard !config.bindings.isEmpty else { throw HotkeyError("Keep at least one enabled shortcut for the listener.") }
        guard Self.resolvedTarget(file) == target, try Self.read(target) == original else {
            throw HotkeyError("The file changed on disk. Reopen it before saving to avoid overwriting those edits.")
        }
        let data = Data(source.utf8)
        guard data != original else { return config }
        try Self.prepare(target)
        try data.write(to: target, options: .atomic)
        original = data
        return config
    }

    private static func prepare(_ file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    static func editor(_ environment: [String: String]) -> String {
        [environment["EDITOR"], environment["VISUAL"]].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? "vi"
    }

    static func editInTerminal(_ file: URL) throws -> Never {
        try prepare(file)
        let editor = editor(ProcessInfo.processInfo.environment)
        // Allow editor flags, but keep the absolute config path out of shell syntax.
        let command = FileManager.default.isExecutableFile(atPath: editor) ? "exec \"$0\" \"$1\"" : "exec \(editor) \"$1\""
        let arguments: [String] = ["sh", "-c", command, editor, file.path]
        var args = arguments.map { strdup($0) }
        args.append(nil)
        defer { for arg in args { free(arg) } }
        _ = args.withUnsafeBufferPointer { execv("/bin/sh", $0.baseAddress!) }
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
