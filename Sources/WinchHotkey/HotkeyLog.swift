import Foundation

enum HotkeyLog {
    static var isAgent: Bool { ProcessInfo.processInfo.environment["WINCH_READY_FILE"] != nil }

    static func report(_ message: String) {
        let text = "winch-hotkey: \(message)"
        if isAgent {
            write(text)
        } else {
            FileHandle.standardError.write(Data("\(text)\n".utf8))
        }
    }

    static func write(_ message: String, to output: FileHandle = .standardError) {
        let stamp = Date().formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .current))
        for line in message.split(whereSeparator: \.isNewline) {
            output.write(Data("\(stamp) \(line)\n".utf8))
        }
    }

    static func forward(_ input: FileHandle, to output: FileHandle = .standardError) async {
        do {
            for try await line in input.bytes.lines {
                write(line, to: output)
            }
        } catch {
            write("winch-hotkey: Could not read command output: \(error.localizedDescription)", to: output)
        }
    }
}
