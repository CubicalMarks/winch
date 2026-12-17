import CoreGraphics
import Darwin
import Foundation

package func lockPath(named name: String) -> String? {
    // Use the same lock regardless of TMPDIR overrides in a terminal or hotkey runner.
    let capacity = confstr(_CS_DARWIN_USER_TEMP_DIR, nil, 0)
    guard capacity > 0 else { return nil }
    var directory = [CChar](repeating: 0, count: capacity)
    guard confstr(_CS_DARWIN_USER_TEMP_DIR, &directory, capacity) == capacity else { return nil }
    let temp = String(decoding: directory.dropLast().map { UInt8(bitPattern: $0) }, as: UTF8.self)
    return (temp as NSString).appendingPathComponent(name)
}

package enum WindowFrameConfirmation {
    package static let standardTimeout: Duration = .milliseconds(20)
    package static let animatedTimeout: Duration = .milliseconds(250)
}

extension Desktop {
    package func withWindowHistory(
        skipIfBusy: Bool = false,
        _ update: (inout WindowHistory) throws(WinchError) -> Void
    ) throws(WinchError) {
        try withWindowHistory(skipIfBusy: skipIfBusy) { history, _ throws(WinchError) in
            try update(&history)
        }
    }

    func withWindowHistory(
        skipIfBusy: Bool = false,
        _ update: (inout WindowHistory, (WindowHistory) throws(WinchError) -> Void) throws(WinchError) -> Void
    ) throws(WinchError) {
        guard let lockPath = lockPath(named: "window-focus-resize.lock") else {
            throw WinchError("Could not locate the window geometry lock.")
        }
        let lock = open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard lock >= 0 else { throw WinchError("Could not open the window geometry lock.") }
        defer { close(lock) }
        if flock(lock, LOCK_EX | LOCK_NB) != 0 {
            if errno == EWOULDBLOCK {
                if skipIfBusy { return }
                throw WinchError("Another Winch command is in progress.")
            }
            throw WinchError("Could not acquire the window geometry lock.")
        }

        let storage: SharedWindowHistory
        let original: WindowHistory
        do {
            storage = try SharedWindowHistory.openForLoginSession()
            original = try storage.load()
        } catch {
            throw WinchError("Could not read Winch history: \(error.localizedDescription)")
        }

        var saved = original
        func checkpoint(_ history: WindowHistory) throws(WinchError) {
            guard history != saved else { return }
            do {
                try storage.save(history)
                saved = history
            } catch {
                throw WinchError("Could not save Winch history: \(error.localizedDescription)")
            }
        }

        var history = original
        try update(&history, checkpoint)
        try checkpoint(history)
    }

    package func updateFocusedWindow(
        missingWindow: String,
        confirmationTimeout: Duration = WindowFrameConfirmation.standardTimeout,
        _ update: (AccessibleWindow, CGRect, CGRect?) throws(WinchError) -> Bool
    ) throws(WinchError) {
        try withFocusedWindow(missingWindow: missingWindow) { (window, original, bounds, identity, history) throws(WinchError) in
            if try update(window, original, bounds), let identity,
                let applied = window.frameAfterUpdate(from: original, timeout: confirmationTimeout),
                applied != original
            {
                history.recordFrame(original, for: identity)
            }
        }
    }

    package func withFocusedWindow(
        missingWindow: String,
        _ update: (AccessibleWindow, CGRect, CGRect?, WindowIdentity?, inout WindowHistory) throws(WinchError) -> Void
    ) throws(WinchError) {
        guard let window = focusedWindow else { throw WinchError(missingWindow) }

        // Drop overlapping geometry key repeats rather than letting them queue.
        try withWindowHistory(skipIfBusy: true) { (history) throws(WinchError) in
            guard let original = window.frame else {
                throw WinchError("Could not read the focused window's bounds.")
            }
            try update(window, original, visibleDisplayBounds(for: original), focusedWindowIdentity, &history)
        }
    }
}
