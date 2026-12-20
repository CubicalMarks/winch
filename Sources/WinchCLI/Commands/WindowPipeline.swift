import Foundation
import Winch
import WinchOutput

enum WindowInput: Equatable {
    case automatic, focused
    case id(UInt32)

    static func parseID(_ value: String) -> UInt32? {
        guard value.utf8.allSatisfy({ (48...57).contains($0) }), let id = UInt32(value), id != 0 else { return nil }
        return id
    }

    // nil selects the focused window. An empty array is an empty pipe, never focus.
    func resolve(fd: Int32) throws(WinchError) -> [UInt32]? {
        switch self {
        case .focused: return nil
        case .id(let id): return [id]
        case .automatic: break
        }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw WinchError("Could not check standard input.") }
        guard info.st_mode & S_IFMT == S_IFIFO else {
            if info.st_mode & S_IFMT == S_IFREG {
                throw WinchError("Pipe window IDs with cat or use -focused to ignore redirected input.")
            }
            return nil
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
        case command(WindowCommand)
        case focus
        case inspect(json: Bool)
    }
    let action: Action
    let ids: [UInt32]?

    init(arguments: [String], fd: Int32 = STDIN_FILENO) throws(WinchError) {
        var input = WindowInput.automatic
        var command: [String] = []
        var args = arguments[...]
        while let arg = args.popFirst() {
            switch arg {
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

        if command == ["inspect"] || command == ["inspect", "-json"] {
            action = .inspect(json: command.count == 2)
        } else if command == ["focus"] {
            action = .focus
        } else if let parsed = WindowCommand(arguments: command) {
            switch parsed {
            case .focus, .zen:
                guard input == .automatic else { throw WinchError(CommandHelp.usageError(command.first)) }
                action = .command(parsed)
                ids = nil
                return
            default: action = .command(parsed)
            }
        } else {
            throw WinchError(CommandHelp.usageError(command.first))
        }

        ids = try input.resolve(fd: fd)
        if case .focus = action, ids?.count != 1 {
            throw WinchError("Focus requires exactly one window ID or a direction or last.")
        }
    }

    @MainActor
    func run() throws(WinchError) -> Int32 {
        if case .inspect(let json) = action {
            let desktop = try Desktop.current()
            let requested: [UInt32]
            if let ids {
                requested = ids
            } else if let id = desktop.focusedWindow?.id {
                requested = [id]
            } else {
                throw WinchError("No focused window to inspect.")
            }
            let windows = Dictionary(uniqueKeysWithValues: desktop.windowInfo(ids: Set(requested)).map { ($0.id, $0) })
            var rows: [WindowInfo] = []
            let status = Self.batch(requested) { id throws(WinchError) in
                guard let row = windows[id] else { throw WinchError("Window unavailable.") }
                rows.append(row)
            }
            if json {
                if requested.count != 1 {
                    print(try WindowQuery.json(rows))
                } else if let row = rows.first {
                    print(try WindowQuery.json(row))
                }
            } else {
                for row in rows { print(WindowQuery.describe(row)) }
            }
            return status
        }
        guard let ids else {
            if case .command(let command) = action { try command.run() }
            return 0
        }
        let desktop = try Desktop.current()
        let identities = desktop.windowIdentities(for: Set(ids))
        return Self.batch(ids) { id throws(WinchError) in
            guard let identity = identities[id] else { throw WinchError("Window unavailable.") }
            let target = try desktop.targeting(identity)
            switch action {
            case .focus: try target.focusTarget()
            case .command(let command): try command.run(target: target)
            case .inspect: break
            }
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
