import Foundation
import Winch
import WinchOutput

struct WindowQuery {
    enum Output { case ids, tsv, json }
    private var output: Output
    private let app, title, text: WindowText?
    private let fuzzy: Bool
    private var bundle: String?
    private(set) var pid: pid_t?
    private var desktop, display: Int?
    private var visible = false
    private var hidden = false
    private var minimized = false

    private(set) var includeInactive = false

    init?(arguments: [String]) throws(WinchError) {
        output = arguments.first == "find" ? .ids : .tsv
        var options = arguments.dropFirst()
        var seen = Set<String>()
        var mode: WindowText.Mode?
        var app: String?
        var title: String?
        var text: String?
        while let option = options.popFirst() {
            if !option.hasPrefix("-") {
                guard text == nil, !option.isEmpty else { return nil }
                text = option
                continue
            }
            if let selected = WindowText.Mode(rawValue: option) {
                guard mode == nil else { return nil }
                mode = selected
                continue
            }
            guard seen.insert(option).inserted else { return nil }
            switch option {
            case "-json" where output == .tsv: output = .json
            case "-visible": visible = true
            case "-hidden": hidden = true
            case "-minimized": minimized = true
            default:
                guard let value = options.popFirst(), !value.isEmpty else { return nil }
                switch option {
                case "-app": app = value
                case "-bundle": bundle = value
                case "-title": title = value
                case "-pid":
                    guard let number = pid_t(value), number > 0 else { return nil }
                    pid = number
                case "-desktop":
                    includeInactive = true
                    if value == "all" { continue }
                    guard let number = positiveInteger(value) else { return nil }
                    desktop = number
                case "-display":
                    guard let number = positiveInteger(value) else { return nil }
                    display = number
                default: return nil
                }
            }
        }
        guard mode == nil || app != nil || title != nil || text != nil else { return nil }
        fuzzy = mode == .fuzzy
        func matcher(_ value: String?) throws(WinchError) -> WindowText? {
            guard let value else { return nil }
            do { return try WindowText(value, mode: mode) } catch {
                throw WinchError("Invalid regular expression: \(value.debugDescription)")
            }
        }
        self.app = try matcher(app)
        self.title = try matcher(title)
        self.text = try matcher(text)
    }

    private func applicationScore(_ name: String, _ bundleID: String?) -> Int? {
        if let bundle, bundleID != bundle { return nil }
        guard let app else { return 0 }
        return app.score(name)
    }

    func matchesApplication(name: String, bundleID: String?) -> Bool {
        applicationScore(name, bundleID) != nil
    }

    func matches(_ row: WindowInfo) -> Bool {
        score(row) != nil
    }

    private func score(_ row: WindowInfo) -> Int? {
        if let pid, row.pid != pid { return nil }
        if let display, row.display != display { return nil }
        if let desktop, row.desktop != desktop { return nil }
        if visible && !row.visible { return nil }
        if hidden && !row.hidden { return nil }
        if minimized && row.minimized != true { return nil }
        guard var total = applicationScore(row.app, row.bundle) else { return nil }
        if let title {
            guard let score = title.score(row.title) else { return nil }
            total += score
        }
        if let text {
            guard let best = [text.score(row.app), text.score(row.title)].compactMap({ $0 }).max() else { return nil }
            total += best
        }
        return total
    }

    func results(_ windows: [WindowInfo]) -> [WindowInfo] {
        guard fuzzy else { return windows.filter(matches) }
        return windows.compactMap { row in score(row).map { (row, $0) } }
            .sorted { $0.1 > $1.1 }
            .map { $0.0 }
    }

    @MainActor
    static func inspect(ids: [UInt32]?, alias: String?, asJSON: Bool) throws(WinchError) -> Int32 {
        if ids == [] {
            return try inspect(requested: [], windows: [:], asJSON: asJSON)
        }
        let desktop = try Desktop.current()
        let requested: [UInt32]
        var owner: pid_t?
        if let alias {
            let identity = try WindowAlias.target(alias, in: desktop).identity
            requested = [identity.id]
            owner = identity.pid
        } else if let ids {
            requested = ids
        } else if let id = desktop.focusedWindow?.id {
            requested = [id]
        } else {
            throw WinchError("No focused window to inspect.")
        }

        let windows = Dictionary(uniqueKeysWithValues: desktop.windowInfo(ids: Set(requested)).map { ($0.id, $0) })
        return try inspect(requested: requested, windows: windows, owner: owner, asJSON: asJSON)
    }

    static func inspect(
        requested: [UInt32], windows: [UInt32: WindowInfo], owner: pid_t? = nil, asJSON: Bool,
        write: (String) -> Void = { print($0) }, report: (String) -> Void = { fail($0) }
    ) throws(WinchError) -> Int32 {
        var rows: [WindowInfo] = []
        let status = WindowPipeline.batch(requested, report: report) { id throws(WinchError) in
            guard let row = windows[id], owner == nil || row.pid == owner else { throw WinchError("Window unavailable.") }
            rows.append(row)
        }
        try printRows(rows, asJSON: asJSON, requested: requested.count, write: write, text: describe)
        return status
    }

    func run(_ windows: [WindowInfo]) throws(WinchError) -> Int32 {
        let rows = results(windows)
        if output == .ids {
            for row in rows { print(row.id) }
            return rows.isEmpty ? 1 : 0
        }
        try Self.printRows(rows, asJSON: output == .json, text: Self.tsv)
        return 0
    }

    static func printRows<Row: Encodable>(
        _ rows: [Row], asJSON: Bool, requested: Int? = nil, header: String? = nil, write: (String) -> Void = { print($0) },
        text: (Row) -> String
    ) throws(WinchError) {
        if !asJSON {
            if let header { write(header) }
            for row in rows { write(text(row)) }
        } else if requested == 1 {
            // A failed single target prints nothing.
            if let row = rows.first { write(try json(row)) }
        } else {
            write(try json(rows))
        }
    }

    static func json(_ value: some Encodable) throws(WinchError) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        do { return String(decoding: try encoder.encode(value), as: UTF8.self) } catch {
            throw WinchError("Could not encode window information.")
        }
    }

    static func tsv(_ row: WindowInfo) -> String {
        func escape(_ value: String) -> String {
            value.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\t", with: "\\t")
                .replacingOccurrences(of: "\r", with: "\\r")
                .replacingOccurrences(of: "\n", with: "\\n")
        }
        return "\(row.id)\t\(escape(row.app))\t\(escape(row.title ?? ""))"
    }

    static func describe(_ row: WindowInfo) -> String {
        let frame = row.frame.map { "\($0.x),\($0.y) \($0.width)x\($0.height)" } ?? "?"
        return """
            \(tsv(row))
              pid \(row.pid)  bundle \(row.bundle ?? "?")
              frame \(frame)  display \(row.display.map(String.init) ?? "?")  desktop \(row.desktop.map(String.init) ?? "?")
              focused \(row.focused)  visible \(row.visible)  hidden \(row.hidden)
              minimized \(row.minimized.map(String.init) ?? "?")  fullscreen \(row.fullscreen.map(String.init) ?? "?")
            """
    }
}
