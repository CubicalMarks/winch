import Darwin
import Foundation

package var accessibilityPane: String {
    if #available(macOS 27.3, *) { return "System & App Protection Override" }
    if #available(macOS 27, *) { return "Device Control and Data Access" }
    return "Accessibility"
}

package let windowControlHint =
    "Allow your terminal or shortcut runner in System Settings → Privacy & Security → \(accessibilityPane). Use + if missing, then retry."

package func diagnostic(
    _ message: String, environment: [String: String] = ProcessInfo.processInfo.environment,
    isTerminal: Bool = isatty(STDERR_FILENO) != 0
) -> String {
    // A terminal launched by a shortcut can inherit the listener's log flag.
    guard !isTerminal else { return message }
    guard environment["WINCH_READY_FILE"] != nil || environment["WINCH_HOTKEY_LOG"] == "1" else { return message }
    let stamp = Date().formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .current))
    return message.components(separatedBy: "\n").map { "\(stamp) \($0)" }.joined(separator: "\n")
}

@discardableResult
package func fail(_ message: String, status: Int32 = 1) -> Int32 {
    FileHandle.standardError.write(Data((diagnostic(message) + "\n").utf8))
    return status
}
