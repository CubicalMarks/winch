import Darwin
import Foundation
import WinchOutput

func reportHotkeyError(_ message: String) {
    fail("winch-hotkey: \(message)")
}

enum HotkeyLog {
    private static let limit = 128 * 1024
    private static let interval = DispatchTimeInterval.seconds(60 * 60)

    static func start() -> DispatchSourceTimer {
        truncateIfNeeded()
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { truncateIfNeeded() }
        timer.resume()
        return timer
    }

    static func truncateIfNeeded(_ output: Int32 = STDERR_FILENO) {
        var info = stat()
        guard fstat(output, &info) == 0, info.st_size > limit,
            info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(), info.st_nlink == 1
        else { return }

        var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(output, F_GETPATH, &buffer) == 0,
            String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self).hasSuffix("/winch/hotkey.log")
        else { return }

        // Truncation leaves the offset unchanged. Make inherited writers append at the new end.
        let flags = fcntl(output, F_GETFL)
        guard flags >= 0, fcntl(output, F_SETFL, flags | O_APPEND) == 0 else { return }
        _ = ftruncate(output, 0)
    }
}
