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
    package static func withWindowHistory(
        skipIfBusy: Bool = false, waitForLock: Duration = .zero,
        _ update: (inout WindowHistory) throws(WinchError) -> Void
    ) throws(WinchError) {
        try withHistoryStorage(skipIfBusy: skipIfBusy, waitForLock: waitForLock) { (storage) throws(WinchError) in
            try storage.update(update)
        }
    }

    static func withHistoryStorage(
        skipIfBusy: Bool = false, waitForLock: Duration = .zero,
        _ run: (SharedWindowHistory) throws(WinchError) -> Void
    ) throws(WinchError) {
        try withWindowLock(skipIfBusy: skipIfBusy, waitForLock: waitForLock) { () throws(WinchError) in
            let storage: SharedWindowHistory
            do {
                storage = try SharedWindowHistory.openForLoginSession()
            } catch {
                throw WinchError("Could not read Winch history: \(error.localizedDescription)")
            }

            try run(storage)
        }
    }

    static func withWindowLock(
        at path: String? = lockPath(named: "window-focus-resize.lock"), skipIfBusy: Bool = false, waitForLock: Duration = .zero,
        _ run: () throws(WinchError) -> Void
    ) throws(WinchError) {
        guard let path else {
            throw WinchError("Could not locate the window geometry lock.")
        }
        let lock = open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard lock >= 0 else { throw WinchError("Could not open the window geometry lock.") }
        defer { close(lock) }
        let deadline = ContinuousClock.now + waitForLock
        while flock(lock, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK else { throw WinchError("Could not acquire the window geometry lock.") }
            if ContinuousClock.now >= deadline {
                if skipIfBusy { return }
                throw WinchError("Another Winch command is in progress.")
            }
            Thread.sleep(forTimeInterval: 0.002)
        }
        try run()
    }

    package func updateTargetWindow(
        missingWindow: String,
        confirmationTimeout: Duration = WindowFrameConfirmation.standardTimeout,
        _ update: (AccessibleWindow, CGRect, CGRect?) throws(WinchError) -> Bool
    ) throws(WinchError) {
        try withTargetWindow(missingWindow: missingWindow) { (window, original, bounds, identity, history) throws(WinchError) in
            if try update(window, original, bounds), let identity,
                let applied = window.frameAfterUpdate(from: original, timeout: confirmationTimeout),
                applied != original
            {
                history.recordFrame(original, for: identity)
            }
        }
    }

    package func withTargetWindow(
        missingWindow: String,
        _ update: (AccessibleWindow, CGRect, CGRect?, WindowIdentity?, inout WindowHistory) throws(WinchError) -> Void
    ) throws(WinchError) {
        try withWindowFrame(missingWindow: missingWindow) { (window, original, identity, history) throws(WinchError) in
            try update(window, original, visibleDisplayBounds(for: original), identity, &history)
        }
    }

    func withWindowFrame(
        missingWindow: String,
        _ update: (AccessibleWindow, CGRect, WindowIdentity?, inout WindowHistory) throws(WinchError) -> Void
    ) throws(WinchError) {
        guard let window = targetWindow else {
            throw selection == nil ? WinchError(missingWindow) : WinchError.inaccessibleTarget
        }

        // Allow a smooth hotkey repeat to catch the end of the previous step without queuing.
        try Self.withWindowHistory(skipIfBusy: selection == nil, waitForLock: motion.lockWait) { (history) throws(WinchError) in
            if let selection, !targetIsCurrent(selection.identity) { throw WinchError("Window unavailable.") }
            guard let original = window.frame else {
                throw WinchError("Could not read the window's bounds.")
            }
            try update(window, original, targetIdentity, &history)
        }
    }
}

extension Desktop {
    // Queries and setters must break equal-overlap ties in the same order as list.
    private func geometryDisplay(for frame: CGRect) throws(WinchError) -> (number: Int, bounds: CGRect) {
        let ids = Self.activeDisplayIDs()
        guard let index = displayIndex(for: frame, in: ids.map(CGDisplayBounds)),
            let screen = Self.screensWithIDs().first(where: { $0.id == ids[index] })
        else { throw WinchError("Could not locate the window’s display.") }
        return (index + 1, Self.usableBounds(for: (screen.bounds, screen.screen)))
    }

    package func geometry(_ applied: CGRect?) throws(WinchError) -> (CGWindowID, CGRect, Int) {
        guard let id = targetIdentity?.id,
            let frame = applied ?? targetWindow?.frame ?? selection.flatMap({ serverWindow($0.identity)?.frame })
        else { throw WinchError("Could not read the window’s bounds.") }
        let display = try geometryDisplay(for: frame)
        return (id, frame.offsetBy(dx: -display.bounds.minX, dy: -display.bounds.minY), display.number)
    }

    package func setGeometry(_ resolve: (CGRect, CGRect) -> CGRect) throws(WinchError) -> CGRect {
        var failed = false
        var result: CGRect?
        try withWindowFrame(missingWindow: "No focused window to arrange.") {
            (window, original, identity, history) throws(WinchError) in
            guard let identity else { throw WinchError("Could not identify the window.") }
            let frame = resolve(original, try geometryDisplay(for: original).bounds)
            guard frame != original else {
                result = original
                return
            }
            failed = !applyFrame(frame, from: original, to: window)
            guard let applied = window.frameAfterUpdate(from: original, timeout: WindowFrameConfirmation.animatedTimeout) else {
                failed = true
                return
            }
            result = applied
            if applied != original { history.recordFrame(original, for: identity) }
        }
        guard !failed, let result else { throw WinchError("Could not apply the requested geometry.") }
        return result
    }
}
