import Foundation

package func diagnostic(_ message: String, environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
    guard environment["WINCH_READY_FILE"] != nil || environment["WINCH_HOTKEY_LOG"] == "1" else { return message }
    let stamp = Date().formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .current))
    return message.components(separatedBy: "\n").map { "\(stamp) \($0)" }.joined(separator: "\n")
}

@discardableResult
package func fail(_ message: String, status: Int32 = 1) -> Int32 {
    FileHandle.standardError.write(Data((diagnostic(message) + "\n").utf8))
    return status
}
