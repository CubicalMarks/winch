import CoreGraphics
import Darwin
import Foundation
import Testing

@testable import Winch
@testable import WinchCLI

@Test func focusLastTogglesAfterSwitchingAndIgnoresReselection() {
    let launch = Date(timeIntervalSince1970: 12345)
    let previous = WindowIdentity(pid: 100, id: 1, launchedAt: launch)
    let source = WindowIdentity(pid: 100, id: 2, launchedAt: launch)
    let destination = WindowIdentity(pid: 100, id: 3, launchedAt: launch)
    var history = WindowHistory()
    history.recordFocus(from: previous, to: source)
    history.focusStackTraversal = .init(direction: .right, entryID: previous.id, focusedID: source.id)
    history.recordFocus(from: source, to: destination)
    history.recordFocus(from: destination, to: destination)
    #expect(history.focusStackTraversal == nil)
    #expect(history.recentWindows == [destination, source, previous])

    history.recordFocus(from: destination, to: source)
    #expect(history.recentWindows == [source, destination, previous])
}

@Test func focusLastSkipsUnavailableWindowsAndTogglesTheRemainingPair() {
    let windows = (1...5).map { WindowIdentity(pid: 100, id: UInt32($0), launchedAt: .distantPast) }
    var history = WindowHistory()
    for window in windows { history.recordFocus(from: nil, to: window) }
    var requested: [WindowIdentity] = []
    let failure = history.focusLast(from: windows[4]) { target throws(WinchError) in
        requested.append(target)
        if target != windows[1] { throw .windowGone }
    }
    #expect(failure == nil)
    #expect(requested == [windows[3], windows[2], windows[1]])
    #expect(history.recentWindows == [windows[1], windows[4], windows[0]])
    let retry = history.focusLast(from: windows[1]) { target in #expect(target == windows[4]) }
    #expect(retry == nil)
    #expect(history.recentWindows == [windows[4], windows[1], windows[0]])
}

@Test func focusLastKeepsSkippedWindowsUntilTheyAreShownAgain() {
    let older = WindowIdentity(pid: 100, id: 1, launchedAt: .distantPast)
    let skipped = WindowIdentity(pid: 100, id: 2, launchedAt: .distantPast)
    let current = WindowIdentity(pid: 100, id: 3, launchedAt: .distantPast)
    var history = WindowHistory()
    history.recordFocus(from: older, to: skipped)
    history.recordFocus(from: skipped, to: current)
    let failure = history.focusLast(from: current) { target throws(WinchError) in
        if target == skipped { throw .windowNotShown }
    }
    #expect(failure == nil)
    #expect(history.recentWindows == [older, current, skipped])

    let retry = history.focusLast(from: older) { target throws(WinchError) in
        if target == current { throw .windowGone }
        #expect(target == skipped)
    }
    #expect(retry == nil)
    #expect(history.recentWindows == [skipped, older])
}

@Test func transientFocusFailureKeepsTheWindowForRetryAfterPruningClosedWindows() {
    let older = WindowIdentity(pid: 100, id: 1, launchedAt: .distantPast)
    let busy = WindowIdentity(pid: 100, id: 2, launchedAt: .distantPast)
    let closed = WindowIdentity(pid: 100, id: 3, launchedAt: .distantPast)
    let current = WindowIdentity(pid: 100, id: 4, launchedAt: .distantPast)
    var history = WindowHistory()
    for window in [older, busy, closed, current] { history.recordFocus(from: nil, to: window) }
    let failure = history.focusLast(from: current) { target throws(WinchError) in
        if target == closed { throw .windowGone }
        #expect(target == busy)
        throw WinchError("Could not switch to the selected desktop.")
    }
    #expect(failure?.message == "Could not switch to the selected desktop.")
    #expect(history.recentWindows == [current, busy, older])
    let retry = history.focusLast(from: current) { target in #expect(target == busy) }
    #expect(retry == nil)
    #expect(history.recentWindows == [busy, current, older])
}

@Test func focusLastUsesTheMostRecentWindowAfterAnExternalFocusChange() {
    let first = WindowIdentity(pid: 100, id: 1, launchedAt: .distantPast)
    let second = WindowIdentity(pid: 100, id: 2, launchedAt: .distantPast)
    let external = WindowIdentity(pid: 200, id: 3, launchedAt: .distantPast)
    var history = WindowHistory()
    history.recordFocus(from: first, to: second)
    let failure = history.focusLast(from: external) { target in #expect(target == second) }
    #expect(failure == nil)
    #expect(history.recentWindows == [second, external, first])
}

@Test func focusLastCanReadLegacySingleWindowHistory() throws {
    let previous = WindowIdentity(pid: 100, id: 1, launchedAt: .distantPast)
    let data = try JSONEncoder().encode(["previousFocus": previous])
    let history = try JSONDecoder().decode(WindowHistory.self, from: data)
    #expect(history.recentWindows == [previous])
}

@Test func exhaustedFocusHistoryDiscardsUnavailableWindowsAcrossCommands() throws {
    let name = "/winch-test-\(UUID().uuidString.prefix(16))"
    defer { _ = shm_unlink(name) }
    let storage = try SharedWindowHistory(name: name)
    let closed = WindowIdentity(pid: 100, id: 1, launchedAt: .distantPast)
    let current = WindowIdentity(pid: 200, id: 2, launchedAt: .distantPast)
    try storage.update { history in
        history.recordFocus(from: closed, to: current)
        let failure = history.focusLast(from: current) { target throws(WinchError) in
            #expect(target == closed)
            throw .windowGone
        }
        #expect(failure != nil)
    }
    #expect(storage.load().recentWindows == [current])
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
    history.recordSnapCycle(progress)
    try storage.save(history)

    let reopened = try SharedWindowHistory(name: region)
    var resumed = reopened.load()
    #expect(resumed.recentWindows == [first, second])
    #expect(resumed.snapCycle(for: first) == progress)
    #expect(resumed.popChange(for: relaunched) == nil)
    #expect(resumed.popChange(for: first)?.frame == intermediate)
    #expect(resumed.snapCycle(for: first) == nil)
    #expect(resumed.popChange(for: first)?.frame == original)
    #expect(resumed.popChange(for: first) == nil)
    try reopened.save(resumed)
    #expect(storage.load() == resumed)
    #expect(resumed.popChange(for: second)?.frame == intermediate)
}

@Test func historyKeepsOnlyTheLatestFiftyFrameChanges() throws {
    var history = WindowHistory()
    let window = WindowIdentity(pid: 100, id: 1, launchedAt: Date(timeIntervalSince1970: 12345))
    let frame = CGRect(x: 0, y: 0, width: 500, height: 300)

    for index in 0...50 {
        history.recordFrame(frame.offsetBy(dx: CGFloat(index), dy: 0), for: window)
    }
    for index in (1...50).reversed() {
        #expect(history.popChange(for: window)?.frame.minX == CGFloat(index))
    }
    #expect(history.popChange(for: window) == nil)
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
    history.recordSnapCycle(
        SnapCycleProgress(
            window: second, command: snap.settings, bounds: frame, requested: frame, applied: frame
        ))

    let data = try JSONEncoder().encode(history)
    #expect(try JSONDecoder().decode(WindowHistory.self, from: data) == history)
    var record = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    var progress = try #require((record.removeValue(forKey: "snapCycles") as? [[String: Any]])?.first)
    record["lastSnapCycle"] = progress
    let legacy = try JSONSerialization.data(withJSONObject: record)
    #expect(try JSONDecoder().decode(WindowHistory.self, from: legacy) == history)
    var command = try #require(progress["command"] as? [String: Any])
    command["placement"] = "futurePlacement"
    progress["command"] = command
    record["lastSnapCycle"] = progress
    let newer = try JSONSerialization.data(withJSONObject: record)
    let recovered = try JSONDecoder().decode(WindowHistory.self, from: newer)
    #expect(recovered == expected)
    #expect(recovered.snapCycles.isEmpty)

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
    #expect(recovered.focusStackTraversal == nil)
    #expect(recovered.previewAccessRequestPID == nil)
    #expect(recovered.recentWindows == [b, a])
    #expect(recovered.popChange(for: a)?.frame == second)
    #expect(recovered.popChange(for: a)?.frame == first)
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
    #expect(history.popChange(for: window) == WindowHistory.FrameChange(window: window, frame: frame, desktopID: nil))
    #expect(history.popChange(for: window) == WindowHistory.FrameChange(window: window, frame: frame, desktopID: 42))
    #expect(history.popChange(for: window) == nil)
}

@Test(arguments: ["left", "right"])
func constrainedWindowsAdvanceIndependentlyAcrossBatches(_ side: String) throws {
    let command = try #require(SnapCommand(arguments: [side, "-cycle"]))
    let bounds = CGRect(x: 0, y: 0, width: 1200, height: 900)
    let half = try #require(command.frame(in: bounds))
    let clamped = CGRect(x: side == "left" ? 0 : 740, y: 0, width: 460, height: 900)
    let first = WindowIdentity(pid: 100, id: 1, launchedAt: Date(timeIntervalSince1970: 12345))
    let second = WindowIdentity(pid: 100, id: 2, launchedAt: first.launchedAt)
    var history = WindowHistory()
    for window in [first, second] {
        history.recordSnapCycle(.init(window: window, command: command.settings, bounds: bounds, requested: half, applied: clamped))
    }
    history = try JSONDecoder().decode(WindowHistory.self, from: JSONEncoder().encode(history))
    for window in [first, second] {
        let next = command.frame(in: bounds, from: clamped, for: window, continuing: history.snapCycle(for: window))
        #expect(next?.width == 800)
        history.recordFrame(clamped, for: window)
        #expect(history.snapCycle(for: window) == nil)
    }
}

@Test func fullSharedHistoryEvictsOldSnapProgressBeforeUndo() throws {
    let region = "/winch-test-\(UUID().uuidString.prefix(16))"
    defer { _ = shm_unlink(region) }
    let storage = try SharedWindowHistory(name: region)
    let frame = CGRect(x: 25, y: 48, width: 1440, height: 900)
    let settings = SnapSettings(placement: .right, cycle: .all, gap: 12)
    var history = WindowHistory()
    for id in 1...50 {
        let window = WindowIdentity(pid: 12345, id: UInt32(id), launchedAt: Date(timeIntervalSince1970: 12345))
        history.recordFrame(frame, desktopID: 5, for: window)
        history.recordFocus(from: nil, to: window)
        history.recordSnapCycle(.init(window: window, command: settings, bounds: frame, requested: frame, applied: frame))
    }
    try storage.save(history)
    var saved = storage.load()
    #expect(saved.snapCycles.count < history.snapCycles.count)
    #expect(saved.snapCycles.last == history.snapCycles.last)
    #expect(saved.recentWindows == history.recentWindows)
    for progress in history.snapCycles {
        #expect(saved.popChange(for: progress.window)?.frame == frame)
    }
}

@Test func recentSnapsAreScopedToTheDesktopAndDisplayAndExpire() throws {
    let bounds = CGRect(x: 0, y: 0, width: 1200, height: 800)
    let other = bounds.offsetBy(dx: 1200, dy: 0)
    let now = Date(timeIntervalSince1970: 12345)
    let settings = SnapSettings(placement: .left, cycle: .all, gap: 0)
    var history = WindowHistory()
    for (index, display) in [bounds, bounds, other].enumerated() {
        let window = WindowIdentity(pid: 1, id: UInt32(index + 1), launchedAt: now)
        history.recordSnapCycle(
            .init(
                window: window, command: settings, bounds: display, requested: display, applied: display,
                desktopID: index == 1 ? 2 : 1, now: now))
    }
    history = try JSONDecoder().decode(WindowHistory.self, from: JSONEncoder().encode(history))
    #expect(history.recentSnap(on: 1, in: bounds, now: now.addingTimeInterval(179))?.window.id == 1)
    #expect(history.recentSnap(on: 1, in: bounds, now: now.addingTimeInterval(180)) == nil)
}
