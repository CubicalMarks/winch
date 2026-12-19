import ApplicationServices
import Darwin
import Foundation
import Testing

@testable import Winch

private let first = WindowIdentity(pid: 100, id: 1, launchedAt: Date(timeIntervalSince1970: 12345))
private let other = WindowIdentity(pid: 100, id: 2, launchedAt: first.launchedAt)
private let frame = CGRect(x: 10, y: 30, width: 400, height: 300)

private func display(_ name: String, _ ids: [UInt64]) -> [String: Any] {
    [
        "Display Identifier": name, "Current Space": ["id64": ids[0]],
        "Spaces": ids.map { ["id64": $0 as Any, "type": 0] as [String: Any] },
    ]
}

@Test func undoSkipsDeletedDesktopsAndAppliesOneEarlierChange() throws {
    let name = "/winch-test-\(UUID().uuidString.prefix(16))"
    defer { _ = shm_unlink(name) }
    let storage = try SharedWindowHistory(name: name)
    var history = WindowHistory()
    history.recordFrame(frame, for: first)
    let resized = frame.offsetBy(dx: 30, dy: 20)
    history.recordFrame(resized, for: first)
    history.recordFrame(frame, desktopID: 10, display: "A", for: first)
    history.recordFrame(frame, for: other)
    history.recordFrame(frame, desktopID: 20, display: "A", for: first)
    history.recordFocus(from: first, to: other)
    try storage.save(history)

    let displays = [display("A", [30, 40]), display("B", [50])]
    var attempts: [UInt64?] = []
    let count = try storage.undo(for: first) { (change) throws(WinchError) in
        attempts.append(change.desktopID)
        if let id = change.desktopID {
            #expect(change.display == "A")
            let destination = try Spaces.moveDestination(.restore(id, display: change.display), from: 30, in: displays) { displays }
            if destination == nil { return .obsolete }
        }
        #expect(change.frame == resized)
        return .applied
    }
    #expect(count == 2)
    #expect(attempts == [20, 10, nil])
    let saved = try SharedWindowHistory(name: name).load()
    #expect(saved.previousChange(for: first)?.frame == frame)
    #expect(saved.previousChange(for: first)?.desktopID == nil)
    #expect(saved.previousChange(for: other)?.frame == frame)
    #expect(saved.previousFocus == first)
}

@Test func skippedChangesStayRemovedWhenTheNextRestoreFails() throws {
    let name = "/winch-test-\(UUID().uuidString.prefix(16))"
    defer { _ = shm_unlink(name) }
    let storage = try SharedWindowHistory(name: name)
    var history = WindowHistory()
    history.recordFrame(frame, for: first)
    history.recordFrame(frame, desktopID: 10, for: first)
    let expected = history
    history.recordFrame(frame, desktopID: 20, for: first)
    try storage.save(history)
    var attempts: [UInt64?] = []
    do {
        _ = try storage.undo(for: first) { (change) throws(WinchError) in
            attempts.append(change.desktopID)
            if change.desktopID == 20 { return .obsolete }
            throw WinchError("Focus timeout")
        }
        Issue.record("Expected an error from the second restore.")
    } catch {
        #expect(error.message == "Focus timeout")
    }
    #expect(attempts == [20, 10])
    let reopened = try SharedWindowHistory(name: name)
    #expect(reopened.load() == expected)
    let skipped = try reopened.undo(for: first) { change in
        #expect(change.desktopID == 10)
        return .applied
    }
    #expect(skipped == 0)
    #expect(storage.load().previousChange(for: first)?.desktopID == nil)
}

@Test func exhaustedUndoCommitsAllSkipsAndDoesNotTouchOtherWindows() throws {
    let name = "/winch-test-\(UUID().uuidString.prefix(16))"
    defer { _ = shm_unlink(name) }
    let storage = try SharedWindowHistory(name: name)
    var history = WindowHistory()
    history.recordFrame(frame, for: other)
    let expected = history
    history.recordFrame(frame, desktopID: 42, for: first)
    try storage.save(history)
    #expect(throws: WinchError.self) { try storage.undo(for: first) { _ in .obsolete } }
    #expect(try SharedWindowHistory(name: name).load() == expected)
    #expect(throws: WinchError.self) {
        try storage.undo(for: first) { _ in
            Issue.record("The removed change should never be retried.")
            return .applied
        }
    }
}

@Test func undoRetainsUnavailableOrUnconfirmedDesktopChanges() throws {
    let a = display("A", [20, 30])
    let b = display("B", [10])
    let malformed: [String: Any] = [
        "Display Identifier": "B", "Current Space": ["id64": UInt64(40)], "Spaces": [["id64": UInt64(40)], [:]],
    ]
    let cases: [([[String: Any]], [[String: Any]], String)] = [
        ([a, b], [a, b], "A"),  // Space is on a different display.
        ([a], [a], "B"),  // Original display disconnected.
        ([a], [a, b], "A"),  // Target reappeared.
        ([a], [], "A"),  // Second read failed.
        ([a, malformed], [a, malformed], "A"),
        ([a], [display("A", [20, 40])], "A"),
        ([], [], "A"),
    ]
    for (before, after, original) in cases {
        #expect(throws: WinchError.self) {
            try Spaces.moveDestination(.restore(10, display: original), from: 20, in: before) { after }
        }
    }
}

@Test func fullDesktopHistoryFitsSharedStorageWithRecentFocus() throws {
    let name = "/winch-test-\(UUID().uuidString.prefix(16))"
    defer { _ = shm_unlink(name) }
    let storage = try SharedWindowHistory(name: name)
    var history = WindowHistory()
    for i in 1...50 {
        let window = WindowIdentity(pid: 99999, id: UInt32(123456 + i), launchedAt: Date())
        history.recordFrame(frame, desktopID: UInt64(10000 + i), display: UUID().uuidString, for: window)
        history.recordFocus(from: first, to: window)
    }
    try storage.save(history)
    #expect(storage.load() == history)
}

@Test func frameFailureLeavesUndoAndSnapCycleIntact() throws {
    let name = "/winch-test-\(UUID().uuidString.prefix(16))"
    defer { _ = shm_unlink(name) }
    let storage = try SharedWindowHistory(name: name)
    var history = WindowHistory()
    history.recordFrame(frame, for: first)
    history.lastSnapCycle = SnapCycleProgress(
        window: first, command: .init(placement: .left, cycle: .all, gap: 0, fillWidth: false),
        bounds: frame, requested: frame, applied: frame
    )
    try storage.save(history)
    #expect(throws: WinchError.self) {
        try storage.undo(for: first) { (_) throws(WinchError) in
            throw WinchError("Could not confirm frame.")
        }
    }
    #expect(storage.load() == history)
    _ = try storage.undo(for: first) { _ in .applied }
    #expect(storage.load().lastSnapCycle == nil)
}

@Test func missingLegacyDesktopRequiresConfirmationAcrossDisplays() throws {
    let displays = [display("A", [20]), display("B", [30])]
    #expect(try Spaces.moveDestination(.restore(10), from: 20, in: displays) { displays } == nil)
    #expect(throws: WinchError.self) {
        try Spaces.moveDestination(.restore(10), from: 20, in: displays) { [display("A", [20])] }
    }
}

private let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
private let writable = AccessibleWindow.WriteAccess(status: .success, settable: true)
private let unsupported = AccessibleWindow.WriteAccess(status: .attributeUnsupported, settable: false)

@Test(arguments: [
    CGPoint(x: -400, y: 0), CGPoint(x: 1000, y: 0), CGPoint(x: 0, y: -300), CGPoint(x: 0, y: 800),
])
func undoRequiresPositiveOverlapOnAnyDisplay(_ outside: CGPoint) throws {
    let target = CGRect(origin: outside, size: frame.size)
    let change = WindowHistory.FrameChange(window: first, frame: target, desktopID: nil, display: nil)
    #expect(try change.frameIsObsolete(from: frame, displays: { [screen] }, access: { _ in writable }))
    #expect(try !change.frameIsObsolete(from: frame, displays: { [screen, target] }, access: { _ in writable }))
    let shifted = screen.offsetBy(dx: outside.x.sign == .minus ? -1 : 1, dy: outside.y.sign == .minus ? -1 : 1)
    #expect(try !change.frameIsObsolete(from: frame, displays: { [shifted] }, access: { _ in writable }))
}

@Test func undoKeepsFrameWhenDisplayReadsFailOrChange() throws {
    let change = WindowHistory.FrameChange(window: first, frame: frame.offsetBy(dx: 1200, dy: 0), desktopID: nil, display: nil)
    for screens: [CGRect] in [[], [.zero], [screen, .null]] {
        #expect(throws: WinchError.self) {
            try change.frameIsObsolete(from: frame, displays: { screens }, access: { _ in writable })
        }
    }
    var reads = 0
    #expect(throws: WinchError.self) {
        try change.frameIsObsolete(
            from: frame,
            displays: {
                reads += 1
                return reads == 1 ? [screen] : [screen, change.frame]
            }, access: { _ in writable })
    }
}

@Test func undoChecksOnlyRequiredWritesAndKeepsReadOnlyOrUncertainEntries() throws {
    let change = WindowHistory.FrameChange(window: first, frame: frame, desktopID: nil, display: nil)
    let moved = frame.offsetBy(dx: 20, dy: 10)
    var resized = frame
    resized.size.width += 20
    for (current, required) in [(moved, kAXPositionAttribute), (resized, kAXSizeAttribute)] {
        let needed = [required, "AXFrame"]
        #expect(try change.frameIsObsolete(from: current, displays: { [screen] }, access: { needed.contains($0) ? unsupported : writable }))
        #expect(try !change.frameIsObsolete(from: current, displays: { [screen] }, access: { $0 == required ? writable : unsupported }))
        for status: AXError in [.success, .cannotComplete, .apiDisabled, .invalidUIElement, .failure] {
            let uncertain = AccessibleWindow.WriteAccess(status: status, settable: false)
            for attr in needed {
                #expect(
                    try !change.frameIsObsolete(from: current, displays: { [screen] }, access: { $0 == attr ? uncertain : unsupported }))
            }
        }
        #expect(try !change.frameIsObsolete(from: current, displays: { [screen] }, access: { $0 == "AXFrame" ? writable : unsupported }))
    }
    #expect(try !change.frameIsObsolete(from: frame, displays: { [screen] }, access: { _ in unsupported }))
}

@Test func undoSkipsUnreachableAndUnsupportedEntriesBeforeApplyingAnOlderMove() throws {
    let name = "/winch-test-\(UUID().uuidString.prefix(16))"
    defer { _ = shm_unlink(name) }
    let storage = try SharedWindowHistory(name: name)
    var history = WindowHistory()
    let moved = frame.offsetBy(dx: 10, dy: 10)
    history.recordFrame(moved, for: first)
    history.recordFrame(frame.insetBy(dx: 20, dy: 20), for: first)
    history.recordFrame(frame.offsetBy(dx: -1000, dy: 0), desktopID: 42, display: "A", for: first)
    try storage.save(history)
    var applied: [CGRect] = []
    let count = try storage.undo(for: first) { (change) throws(WinchError) in
        if try change.frameIsObsolete(from: frame, displays: { [screen] }, access: { $0 == kAXPositionAttribute ? writable : unsupported })
        {
            return .obsolete
        }
        applied.append(change.frame)
        return .applied
    }
    #expect(count == 2)
    #expect(applied == [moved])
    #expect(try SharedWindowHistory(name: name).load() == WindowHistory())
}
