import CoreGraphics
import Darwin
import Foundation
import Testing

@testable import Winch
@testable import WinchCLI

@Test func pickerFocusUpdatesRecencyWithoutReplacingTheFocusLastTarget() {
    let launch = Date(timeIntervalSince1970: 12345)
    let previous = WindowIdentity(pid: 100, id: 1, launchedAt: launch)
    let source = WindowIdentity(pid: 100, id: 2, launchedAt: launch)
    let destination = WindowIdentity(pid: 100, id: 3, launchedAt: launch)
    var history = WindowHistory()
    history.recordFocus(from: previous, to: source)
    history.recordSwitcherFocus(from: source, to: destination)
    #expect(history.previousFocus == previous)
    #expect(history.recentWindows == [destination, source, previous])
}

@Test func historySurvivesReopeningSharedMemoryAndRestoresEachWindowInOrder() throws {
    let region = "/winch-test-\(UUID().uuidString.prefix(16))"
    defer { _ = shm_unlink(region) }
    let launch = Date(timeIntervalSince1970: 12345)
    let first = WindowIdentity(pid: 100, id: 1, launchedAt: launch)
    let second = WindowIdentity(pid: 100, id: 2, launchedAt: launch)
    let relaunched = WindowIdentity(pid: 100, id: 1, launchedAt: launch.addingTimeInterval(60))
    let original = CGRect(x: 10, y: 25, width: 500, height: 300)
    let intermediate = original.offsetBy(dx: 20, dy: 0)

    let storage = try SharedWindowHistory(name: region)
    var history = storage.load()
    #expect(history == WindowHistory())
    history.recordFrame(original, for: first)
    history.recordFrame(intermediate, for: second)
    history.recordFrame(intermediate, for: first)
    history.recordFocus(from: second, to: first)
    let command = try #require(SnapCommand(arguments: ["left", "-cycle"]))
    let progress = SnapCycleProgress(
        window: first, command: command.settings, bounds: CGRect(x: 0, y: 0, width: 1800, height: 1000),
        requested: original, applied: intermediate
    )
    history.lastSnapCycle = progress
    try storage.save(history)

    let reopened = try SharedWindowHistory(name: region)
    var resumed = reopened.load()
    #expect(resumed.previousFocus == second)
    #expect(resumed.recentWindows == [first, second])
    #expect(resumed.lastSnapCycle == progress)
    #expect(resumed.previousChange(for: relaunched)?.frame == nil)
    #expect(resumed.previousChange(for: first)?.frame == intermediate)
    _ = try resumed.undo(for: first) { _ in .applied }
    #expect(resumed.lastSnapCycle == nil)
    #expect(resumed.previousChange(for: first)?.frame == original)
    _ = try resumed.undo(for: first) { _ in .applied }
    #expect(resumed.previousChange(for: first)?.frame == nil)
    #expect(resumed.previousChange(for: second)?.frame == intermediate)
    try reopened.save(resumed)
    #expect(storage.load() == resumed)
}

@Test func historyKeepsOnlyTheLatestFiftyFrameChanges() throws {
    var history = WindowHistory()
    let window = WindowIdentity(pid: 100, id: 1, launchedAt: Date(timeIntervalSince1970: 12345))
    let frame = CGRect(x: 0, y: 0, width: 500, height: 300)

    for index in 0...50 {
        history.recordFrame(frame.offsetBy(dx: CGFloat(index), dy: 0), for: window)
    }
    for index in (1...50).reversed() {
        #expect(history.previousChange(for: window)?.frame.minX == CGFloat(index))
        _ = try history.undo(for: window) { _ in .applied }
    }
    #expect(history.previousChange(for: window)?.frame == nil)
}

@Test func unreadableSnapCyclePreservesTheRestOfWindowHistory() throws {
    let launch = Date(timeIntervalSince1970: 12345)
    let first = WindowIdentity(pid: 100, id: 1, launchedAt: launch)
    let second = WindowIdentity(pid: 100, id: 2, launchedAt: launch)
    let frame = CGRect(x: 10, y: 25, width: 500, height: 300)
    var history = WindowHistory()
    history.recordFrame(frame, for: first)
    history.recordFocus(from: first, to: second)
    history.focusStackTraversal = .init(direction: .right, entryID: 1, focusedID: 2)
    history.previewAccessRequestPID = 100
    let expected = history
    let snap = try #require(SnapCommand(arguments: ["up", "-fill", "-cycle", "-gap", "8"]))
    history.lastSnapCycle = SnapCycleProgress(
        window: second, command: snap.settings, bounds: frame, requested: frame, applied: frame
    )

    let data = try JSONEncoder().encode(history)
    #expect(try JSONDecoder().decode(WindowHistory.self, from: data) == history)
    var record = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    var progress = try #require(record["lastSnapCycle"] as? [String: Any])
    var command = try #require(progress["command"] as? [String: Any])
    command["placement"] = "futurePlacement"
    progress["command"] = command
    record["lastSnapCycle"] = progress
    let newer = try JSONSerialization.data(withJSONObject: record)
    let recovered = try JSONDecoder().decode(WindowHistory.self, from: newer)
    #expect(recovered == expected)
    #expect(recovered.previousChange(for: first)?.frame == frame)
    #expect(recovered.lastSnapCycle == nil)

    record["lastSnapCycle"] = "malformed"
    let malformed = try JSONSerialization.data(withJSONObject: record)
    #expect(try JSONDecoder().decode(WindowHistory.self, from: malformed) == expected)
}

@Test func historySkipsUnreadableEntriesAndKeepsTheirNeighborsInOrder() throws {
    let a = WindowIdentity(pid: 100, id: 1, launchedAt: Date(timeIntervalSince1970: 12345))
    let b = WindowIdentity(pid: 100, id: 2, launchedAt: a.launchedAt)
    let first = CGRect(x: 10, y: 25, width: 500, height: 300)
    let second = first.offsetBy(dx: 20, dy: 0)
    var history = WindowHistory()
    history.recordFrame(first, for: a)
    history.recordFrame(second, for: a)
    history.recordFocus(from: a, to: b)
    var record = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(history)) as? [String: Any])
    for key in ["frameChanges", "recentFocus"] {
        var entries = try #require(record[key] as? [Any])
        entries.insert(["unknown": true], at: 1)
        record[key] = entries
    }
    record["previousFocus"] = false
    record["focusStackTraversal"] = ["direction": "unknown"]
    record["previewAccessRequestPID"] = "invalid"
    let data = try JSONSerialization.data(withJSONObject: record)
    var recovered = try JSONDecoder().decode(WindowHistory.self, from: data)
    #expect(recovered.previousFocus == nil)
    #expect(recovered.focusStackTraversal == nil)
    #expect(recovered.previewAccessRequestPID == nil)
    #expect(recovered.recentWindows == [b, a])
    #expect(recovered.previousChange(for: a)?.frame == second)
    _ = try recovered.undo(for: a) { _ in .applied }
    #expect(recovered.previousChange(for: a)?.frame == first)
}

@Test func unreadableHistoryStartsEmptyAndCanBeSavedAgain() throws {
    let name = "/winch-test-\(UUID().uuidString.prefix(16))"
    defer { _ = shm_unlink(name) }
    let record = try SharedSessionRecord(name: name)
    try record.save("incompatible history")
    let storage = try SharedWindowHistory(name: name)
    var history = storage.load()
    #expect(history == WindowHistory())
    history.previewAccessRequestPID = 123
    try storage.save(history)
    #expect(storage.load() == history)
}

@Test func desktopUndoInterleavesWithOrdinaryFrameChanges() throws {
    let window = WindowIdentity(pid: 100, id: 1, launchedAt: Date())
    let frame = CGRect(x: 20, y: 30, width: 400, height: 500)
    var history = WindowHistory()
    history.recordFrame(frame, desktopID: 42, for: window)
    history.recordFrame(frame, for: window)
    history = try JSONDecoder().decode(WindowHistory.self, from: JSONEncoder().encode(history))
    #expect(history.previousChange(for: window)?.desktopID == nil)
    _ = try history.undo(for: window) { _ in .applied }
    #expect(history.previousChange(for: window)?.desktopID == 42)
    #expect(history.previousChange(for: window)?.frame == frame)
    _ = try history.undo(for: window) { _ in .applied }
    #expect(history.previousChange(for: window)?.desktopID == nil)
}
