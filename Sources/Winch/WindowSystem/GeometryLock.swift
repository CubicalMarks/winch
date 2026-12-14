import CoreGraphics
import Darwin
import Foundation

extension Desktop {
    func updateFocusedWindow(
        missingWindow: String,
        _ update: (AccessibleWindow, CGRect, CGRect?) throws(WinchError) -> Void
    ) throws(WinchError) {
        guard let window = focusedWindow else { throw WinchError(missingWindow) }

        // Prevent interleaved writes without queuing key repeats. Older builds use this lock too.
        let lockPath = (NSTemporaryDirectory() as NSString).appendingPathComponent("window-focus-resize.lock")
        let lock = open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard lock >= 0 else { throw WinchError("Could not open the window geometry lock.") }
        defer { close(lock) }
        if flock(lock, LOCK_EX | LOCK_NB) != 0 {
            if errno == EWOULDBLOCK { return }
            throw WinchError("Could not acquire the window geometry lock.")
        }

        guard let original = window.frame else {
            throw WinchError("Could not read the focused window's bounds.")
        }
        try update(window, original, visibleDisplayBounds(for: original))
    }
}
