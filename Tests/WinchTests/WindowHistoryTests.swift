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
    var history = try storage.load()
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
    var resumed = try reopened.load()
    #expect(resumed.previousFocus == second)
    #expect(resumed.recentWindows == [first, second])
    #expect(resumed.lastSnapCycle == progress)
    #expect(resumed.previousFrame(for: relaunched) == nil)
    #expect(resumed.previousFrame(for: first) == intermediate)
    resumed.discardPreviousFrame(for: first)
    #expect(resumed.lastSnapCycle == nil)
    #expect(resumed.previousFrame(for: first) == original)
    resumed.discardPreviousFrame(for: first)
    #expect(resumed.previousFrame(for: first) == nil)
    #expect(resumed.previousFrame(for: second) == intermediate)
    try reopened.save(resumed)
    #expect(try storage.load() == resumed)
}

@Test func historyKeepsOnlyTheLatestFiftyFrameChanges() {
    var history = WindowHistory()
    let window = WindowIdentity(pid: 100, id: 1, launchedAt: Date(timeIntervalSince1970: 12345))
    let frame = CGRect(x: 0, y: 0, width: 500, height: 300)

    for index in 0...50 {
        history.recordFrame(frame.offsetBy(dx: CGFloat(index), dy: 0), for: window)
    }
    for index in (1...50).reversed() {
        #expect(history.previousFrame(for: window)?.minX == CGFloat(index))
        history.discardPreviousFrame(for: window)
    }
    #expect(history.previousFrame(for: window) == nil)
}
