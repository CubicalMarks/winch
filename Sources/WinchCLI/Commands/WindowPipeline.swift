import AppKit
import Winch
import WinchAliases
import WinchOutput

enum WindowInput: Equatable {
    case automatic, focused
    case id(UInt32)
    case alias(String)

    static func parseID(_ value: String) -> UInt32? {
        guard value.utf8.allSatisfy({ (48...57).contains($0) }), let id = UInt32(value), id != 0 else { return nil }
        return id
    }

    // Explicit aliases and focus bypass ID input. An empty array is an empty pipe, never focus.
    func resolve(fd: Int32) throws(WinchError) -> [UInt32]? {
        switch self {
        case .alias, .focused: return nil
        case .id(let id): return [id]
        case .automatic: break
        }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw WinchError("Could not check standard input.") }
        switch info.st_mode & S_IFMT {
        case S_IFCHR: return nil
        case S_IFIFO: break
        case S_IFSOCK:
            // Some process launchers, including Node, use a socket pair for stdin.
            var type: Int32 = 0
            var size = socklen_t(MemoryLayout.size(ofValue: type))
            guard getsockopt(fd, SOL_SOCKET, SO_TYPE, &type, &size) == 0, type == SOCK_STREAM else {
                throw WinchError("Expected a stream socket for window IDs. Use -focused to ignore stdin.")
            }
        default:
            throw WinchError("Pipe window IDs with cat or use -focused to ignore redirected input.")
        }
        let data: Data
        do { data = try FileHandle(fileDescriptor: fd, closeOnDealloc: false).readToEnd() ?? Data() } catch {
            throw WinchError("Could not read window IDs from stdin.")
        }
        if data.isEmpty { return [] }
        var lines = data.split(separator: 10, omittingEmptySubsequences: false)
        if data.last == 10 { lines.removeLast() }
        var ids: [UInt32] = []
        var seen = Set<UInt32>()
        for (index, line) in lines.enumerated() {
            guard let id = Self.parseID(String(decoding: line, as: UTF8.self)) else {
                throw WinchError("Invalid window ID on line \(index + 1). Expected one positive decimal ID per line.")
            }
            if seen.insert(id).inserted { ids.append(id) }
        }
        return ids
    }
}

struct WindowPipeline {
    enum Action {
        case alias(String)
        case command(WindowCommand)
        case focus
        case inspect(json: Bool)
        case geometry(GeometryCommand)
        case undo
    }
    let action: Action
    let ids: [UInt32]?
    let alias: String?
    var usesFocus: Bool { ids == nil && alias == nil }
    let smoothMilliseconds: Int

    init(arguments: [String], fd: Int32 = STDIN_FILENO) throws(WinchError) {
        var input = WindowInput.automatic
        var smooth: Int?
        var command: [String] = []
        var args = arguments[...]
        while let arg = args.popFirst() {
            switch arg {
            case "-smooth":
                guard !command.isEmpty, smooth == nil else { throw WinchError(CommandHelp.usageError(arguments.first)) }
                smooth = WindowMotion.defaultMilliseconds
                if let value = args.first, !value.hasPrefix("-") {
                    guard value.utf8.allSatisfy({ (48...57).contains($0) }), let ms = Int(value), (0...500).contains(ms)
                    else { throw WinchError("Expected 0 to 500 milliseconds after -smooth.") }
                    smooth = ms
                    args.removeFirst()
                }
            case "-alias":
                guard input == .automatic, let name = args.popFirst(), AliasName.valid(name) else {
                    throw WinchError("Expected one window name after -alias.")
                }
                input = .alias(name)
            case "-id":
                guard input == .automatic, let value = args.popFirst(), let id = WindowInput.parseID(value)
                else { throw WinchError("Expected one positive decimal window ID after -id and no other selector.") }
                input = .id(id)
            case "-focused":
                guard input == .automatic else { throw WinchError("Specify only one window selector.") }
                input = .focused
            default: command.append(arg)
            }
        }

        if case .alias(let name) = input { alias = name } else { alias = nil }
        smoothMilliseconds = smooth ?? 0
        if command == ["inspect"] || command == ["inspect", "-json"] {
            action = .inspect(json: command.count == 2)
        } else if command.first == "geometry", let geometry = GeometryCommand(command.dropFirst()), !geometry.query || smooth == nil {
            action = .geometry(geometry)
        } else if command.count == 2, command[0] == "alias", AliasName.valid(command[1]) {
            action = .alias(command[1])
        } else if command == ["undo"] {
            action = .undo
        } else if command == ["focus"] {
            action = .focus
        } else if let parsed = WindowCommand(arguments: command) {
            action = .command(parsed)
        } else {
            throw WinchError(CommandHelp.usageError(command.first))
        }

        switch action {
        case .command(.swap):
            guard input == .automatic else { throw WinchError(CommandHelp.usageError(command.first)) }
            ids = nil
            return
        case .command(.focus), .command(.zen):
            guard input == .automatic, smooth == nil else { throw WinchError(CommandHelp.usageError(command.first)) }
            ids = nil
            return
        case .alias, .inspect, .focus, .command(.manage), .command(.move(.desktop)):
            guard smooth == nil else { throw WinchError(CommandHelp.usageError(command.first)) }
        case .command, .geometry, .undo: break
        }
        ids = try input.resolve(fd: fd)
        if case .alias = action, let ids, ids.count != 1 {
            throw WinchError("Alias requires exactly one window ID.")
        }
        if case .focus = action, alias == nil, ids?.count != 1 {
            throw WinchError("Focus requires exactly one window ID or a direction or last.")
        }
    }

    @MainActor
    func run() throws(WinchError) -> Int32 {
        let motion: WindowMotion =
            smoothMilliseconds == 0
            ? .instant
            : WindowMotion(
                milliseconds: smoothMilliseconds,
                repeating: ProcessInfo.processInfo.environment["WINCH_HOTKEY_REPEAT"] == "1",
                reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let perform: (Desktop) throws(WinchError) -> Void
        switch action {
        case .undo:
            var undone = Set<WindowIdentity>()
            perform = { target throws(WinchError) in
                try Desktop.current(target, motion: motion).undoTargetWindow(undone: &undone)
            }
        case .geometry(let geometry): return try geometry.run(self, motion: motion)
        case .alias(let name):
            perform = { target throws(WinchError) in
                guard let identity = target.targetIdentity else { throw WinchError("No window to alias.") }
                try Desktop.withAliases { $0[name] = identity }
            }
        case .inspect(let json):
            return try WindowQuery.inspect(ids: ids, alias: alias, asJSON: json)
        case .focus:
            perform = { target throws(WinchError) in try target.focusTarget() }
        case .command(let command):
            if usesFocus {
                try command.run(motion: motion)
                return 0
            }
            perform = { target throws(WinchError) in try command.run(target: target, motion: motion) }
        }
        return try runSelected(perform)
    }

    @MainActor
    func runSelected(_ perform: (Desktop) throws(WinchError) -> Void) throws(WinchError) -> Int32 {
        if let alias {
            try perform(WindowAlias.target(alias, in: Desktop.current()).desktop)
            return 0
        }
        guard let ids else {
            try perform(Desktop.current())
            return 0
        }
        guard !ids.isEmpty else { return 0 }
        let desktop = try Desktop.current()
        let identities = desktop.windowIdentities(for: Set(ids))
        return runTargets(ids, identities: identities, resolve: desktop.targeting, perform: perform)
    }

    func runTargets<T>(
        _ ids: [UInt32], identities: [UInt32: WindowIdentity],
        resolve: (WindowIdentity) throws(WinchError) -> T, perform: (T) throws(WinchError) -> Void
    ) -> Int32 {
        var handled = Set<pid_t>()
        return Self.batch(ids) { id throws(WinchError) in
            guard let identity = identities[id] else { throw WinchError.windowGone }
            guard !handled.contains(identity.pid) else { return }
            let target = try resolve(identity)
            // A missing window may have a usable sibling. Once we act, quit can invalidate all siblings.
            if case .command(.manage(let operation)) = action, operation.affectsApplication {
                handled.insert(identity.pid)
            }
            try perform(target)
        }
    }

    static func batch(
        _ ids: [UInt32], report: (String) -> Void = { fail($0) },
        perform: (UInt32) throws(WinchError) -> Void
    ) -> Int32 {
        var status: Int32 = 0
        for id in ids {
            do { try perform(id) } catch {
                report("Window \(id): \(error.message)")
                status = 1
            }
        }
        return status
    }
}
