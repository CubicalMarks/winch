import Foundation
import Winch

struct WindowQuery {
    enum Output { case ids, tsv, json }
    var output: Output
    private var filters: [String: String] = [:]

    init?(arguments: [String]) {
        output = arguments.first == "find" ? .ids : .tsv
        var options = arguments.dropFirst()
        while let option = options.popFirst() {
            guard filters[option] == nil else { return nil }
            switch option {
            case "-json":
                guard output == .tsv else { return nil }
                output = .json
            case "-visible", "-hidden", "-minimized": filters[option] = ""
            case "-app", "-bundle", "-title", "-pid", "-desktop", "-display":
                guard let value = options.popFirst(), !value.isEmpty else { return nil }
                if ["-pid", "-desktop", "-display"].contains(option) {
                    guard let number = Int32(value), number > 0 else { return nil }
                    filters[option] = String(number)
                } else {
                    filters[option] = value
                }
            default: return nil
            }
        }
    }

    var includeInactive: Bool { filters["-desktop"] != nil }
    var pid: Int32? { filters["-pid"].flatMap(Int32.init) }

    func matches(_ row: WindowInfo) -> Bool {
        filters.allSatisfy { option, value in
            switch option {
            case "-app": row.app.caseInsensitiveCompare(value) == .orderedSame
            case "-bundle": row.bundle == value
            case "-title": row.title?.range(of: value, options: .caseInsensitive) != nil
            case "-pid": row.pid == Int32(value)
            case "-display": row.display == Int(value)
            case "-desktop": row.desktop == Int(value)
            case "-visible": row.visible
            case "-hidden": row.hidden
            case "-minimized": row.minimized == true
            default: false
            }
        }
    }

    func run(_ windows: [WindowInfo]) throws(WinchError) -> Int32 {
        let rows = windows.filter(matches)
        switch output {
        case .json: print(try Self.json(rows))
        case .tsv: for row in rows { print(Self.tsv(row)) }
        case .ids:
            for row in rows { print(row.id) }
            if rows.isEmpty { return 1 }
        }
        return 0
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
