import Darwin
import Foundation
import Testing

@testable import Winch

private let first = WindowIdentity(pid: 100, id: 1, launchedAt: Date(timeIntervalSince1970: 12345))
private let other = WindowIdentity(pid: 100, id: 2, launchedAt: first.launchedAt)
private let frame = CGRect(x: 10, y: 30, width: 400, height: 300)
private let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)

@Test func undoConsumesOneChangeAndKeepsOlderEntries() throws {
    let name = "/winch-test-\(UUID().uuidString.prefix(16))"
    defer { _ = shm_unlink(name) }
    let storage = try SharedWindowHistory(name: name)
    var history = WindowHistory()
    history.recordFrame(frame, for: first)
    history.recordFrame(frame, for: other)
    let expected = history
    history.recordFrame(frame, desktopID: 10, for: first)
    try storage.save(history)
    try storage.undo(
        for: first, isCurrent: { true },
        restore: { change in
            #expect(change.desktopID == 10)
        })
    #expect(try SharedWindowHistory(name: name).load() == expected)
}

@Test(arguments: [true, false])
func failedUndoClearsOnlyThatWindowsHistory(desktop: Bool) throws {
    let name = "/winch-test-\(UUID().uuidString.prefix(16))"
    defer { _ = shm_unlink(name) }
    let storage = try SharedWindowHistory(name: name)
    let relaunched = WindowIdentity(pid: first.pid, id: first.id, launchedAt: first.launchedAt.addingTimeInterval(1))
    var history = WindowHistory()
    history.recordFrame(frame, for: other)
    history.recordFrame(frame, for: relaunched)
    history.recordFocus(from: other, to: first)
    let expected = history
    history.recordFrame(frame, for: first)
    history.recordFrame(frame, desktopID: 11, for: first)
    history.recordFrame(frame, desktopID: desktop ? 10 : nil, for: first)
    history.recordSnapCycle(
        SnapCycleProgress(
            window: first, command: .init(placement: .left, cycle: .all, gap: 0),
            bounds: screen, fraction: .half, applied: frame
        ))
    try storage.save(history)

    var attempts = 0
    do {
        try storage.undo(
            for: first, isCurrent: { true },
            restore: { (change) throws(WinchError) in
                attempts += 1
                if desktop {
                    _ = try Spaces.moveDestination(
                        .restore(10), from: 20,
                        in: [
                            [
                                "Display Identifier": "A", "Current Space": ["id64": UInt64(20)],
                                "Spaces": [["id64": UInt64(20) as Any, "type": 0]],
                            ]
                        ])
                } else {
                    throw WinchError("Restore timeout.")
                }
            })
        Issue.record("Expected a failed restore.")
    } catch {
        #expect(error.message.contains(desktop ? "original desktop" : "Restore timeout"))
        #expect(error.message.contains("Undo history cleared"))
    }
    #expect(attempts == 1)
    let reopened = try SharedWindowHistory(name: name)
    #expect(reopened.load() == expected)
    #expect(throws: WinchError.self) {
        try reopened.undo(for: first, isCurrent: { true }, restore: { _ in Issue.record("Unexpected second attempt.") })
    }
    #expect(reopened.load() == expected)
}

@Test(arguments: [true, false])
func lostFocusBeforeUndoLeavesHistoryIntact(duringSnapshot: Bool) throws {
    let name = "/winch-test-\(UUID().uuidString.prefix(16))"
    defer { _ = shm_unlink(name) }
    let storage = try SharedWindowHistory(name: name)
    var history = WindowHistory()
    history.recordFrame(frame, for: first)
    history.recordFrame(frame, desktopID: 10, for: first)
    try storage.save(history)
    var started = false
    #expect(throws: WinchError.self) {
        try storage.undo(
            for: first, isCurrent: { duringSnapshot },
            restore: { (_) throws(WinchError) in
                started = true
                throw .focusChangedBeforeMove
            })
    }
    #expect(started == duringSnapshot)
    #expect(storage.load() == history)
}

@Test func blockedResizeStopsBeforeDesktopTransferAndClearsHistory() throws {
    let name = "/winch-test-\(UUID().uuidString.prefix(16))"
    defer { _ = shm_unlink(name) }
    let storage = try SharedWindowHistory(name: name)
    var history = WindowHistory()
    history.recordFrame(frame, for: first)
    history.recordFrame(frame, desktopID: 10, for: first)
    try storage.save(history)
    var current = frame
    current.size.width += 100
    var transfers = 0
    #expect(throws: WinchError.self) {
        try storage.undo(
            for: first, isCurrent: { true },
            restore: { (change) throws(WinchError) in
                try change.checkFrame(from: current, displays: [screen], canSetFrame: false, canMove: true, canResize: false)
                transfers += 1
            })
    }
    #expect(transfers == 0)
    #expect(storage.load() == WindowHistory())
}

@Test func undoChecksOnlyRequiredFrameWritesAndAcceptsWholeFrameSupport() throws {
    let change = WindowHistory.FrameChange(window: first, frame: frame, desktopID: 10)
    let moved = frame.offsetBy(dx: 20, dy: 10)
    let both = frame.insetBy(dx: 10, dy: 20)
    try change.checkFrame(from: frame, displays: [screen], canSetFrame: false, canMove: false, canResize: false)
    try change.checkFrame(from: moved, displays: [screen], canSetFrame: false, canMove: true, canResize: false)
    try change.checkFrame(from: both, displays: [screen], canSetFrame: true, canMove: false, canResize: false)
    try change.checkFrame(from: both, displays: [screen], canSetFrame: false, canMove: true, canResize: true)
    #expect(throws: WinchError.self) {
        try change.checkFrame(from: both, displays: [screen], canSetFrame: false, canMove: false, canResize: true)
    }
}

@Test(arguments: [CGPoint(x: -400, y: 0), CGPoint(x: 1000, y: 0), CGPoint(x: 0, y: -300), CGPoint(x: 0, y: 800)])
func undoRequiresPositiveOverlapOnAnyDisplay(_ outside: CGPoint) throws {
    let target = CGRect(origin: outside, size: frame.size)
    let change = WindowHistory.FrameChange(window: first, frame: target, desktopID: nil)
    #expect(throws: WinchError.self) {
        try change.checkFrame(from: frame, displays: [screen], canSetFrame: true, canMove: true, canResize: true)
    }
    let shifted = screen.offsetBy(dx: outside.x.sign == .minus ? -1 : 1, dy: outside.y.sign == .minus ? -1 : 1)
    try change.checkFrame(from: frame, displays: [shifted], canSetFrame: true, canMove: true, canResize: true)
}

@Test(arguments: [WinchError.inaccessibleTarget, .desktopMoveBlocked("Shortcut unavailable")])
func blockedWindowAccessKeepsUndoForRetry(_ error: WinchError) throws {
    let name = "/winch-test-\(UUID().uuidString.prefix(16))"
    defer { _ = shm_unlink(name) }
    let storage = try SharedWindowHistory(name: name)
    var history = WindowHistory()
    history.recordFrame(frame, for: first)
    try storage.save(history)
    #expect(throws: WinchError.self) {
        try storage.undo(for: first, isCurrent: { true }, restore: { _ throws(WinchError) in throw error })
    }
    #expect(storage.load() == history)
}
