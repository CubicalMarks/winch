import Darwin
import Dispatch
import Foundation
import Testing

@testable import Winch
@testable import WinchCLI

@Test func desktopTransferWaitsOneSixthOfAFrame() {
    #expect(Spaces.transferDelayMicroseconds(refreshRate: 50) == 3_333)
    #expect(Spaces.transferDelayMicroseconds(refreshRate: 59.94) == 2_781)
    #expect(Spaces.transferDelayMicroseconds(refreshRate: 60) == 2_778)
    #expect(Spaces.transferDelayMicroseconds(refreshRate: 120) == 1_389)
    #expect(Spaces.transferDelayMicroseconds(refreshRate: 0) == 2_000)
}

@MainActor
@Test func overlappingWindowRepeatsSkipUntilTheMoveFinishes() throws {
    let path = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString).path
    defer { unlink(path) }
    var reads = 0
    try Desktop.withWindowLock(at: path) { () throws(WinchError) in
        try Desktop.withWindowLock(at: path, skipIfBusy: true) { reads += 1 }
    }
    #expect(reads == 0)
    try Desktop.withWindowLock(at: path, skipIfBusy: true) { reads += 1 }
    #expect(reads == 1)
}

@MainActor
@Test func historyWriteRetriesBriefContentionAndTimesOutIfStillBusy() throws {
    let path = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString).path
    let lock = open(path, O_CREAT | O_EXCL | O_RDWR, S_IRUSR | S_IWUSR)
    try #require(lock >= 0)
    defer {
        close(lock)
        unlink(path)
    }
    try #require(flock(lock, LOCK_EX) == 0)
    var writes = 0
    #expect(throws: WinchError.self) {
        try Desktop.withWindowLock(at: path, waitForLock: .milliseconds(5)) { writes += 1 }
    }
    #expect(writes == 0)

    DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(10)) {
        _ = flock(lock, LOCK_UN)
    }
    try Desktop.withWindowLock(at: path, waitForLock: .seconds(1)) { writes += 1 }
    #expect(writes == 1)
}

@Test func overlappingDesktopCommandsWaitForTheTransitionLock() throws {
    let path = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString).path
    let lock = open(path, O_CREAT | O_EXCL | O_RDWR, S_IRUSR | S_IWUSR)
    try #require(lock >= 0)
    defer {
        close(lock)
        unlink(path)
    }
    try #require(flock(lock, LOCK_EX) == 0)

    let started = DispatchSemaphore(value: 0)
    let finished = DispatchSemaphore(value: 0)
    // The test blocks waiting for this worker, so keep it off the shared pool.
    Thread.detachNewThread {
        defer { finished.signal() }
        started.signal()
        do {
            try Spaces.withTransitionLock(at: path) {}
        } catch {
            Issue.record(error)
        }
    }
    try #require(started.wait(timeout: .now() + .seconds(2)) == .success)
    try #require(finished.wait(timeout: .now() + .milliseconds(50)) == .timedOut)
    try #require(flock(lock, LOCK_UN) == 0)
    #expect(finished.wait(timeout: .now() + .seconds(2)) == .success)
}

@Test func parsesDesktopDirectionsAndOneBasedPositions() {
    #expect(DesktopCommand(arguments: ["prev"])?.selection == .previous)
    #expect(DesktopCommand(arguments: ["next"])?.selection == .next)
    #expect(DesktopCommand(arguments: ["1"])?.selection == .number(1))
    #expect(DesktopCommand(arguments: ["10"])?.selection == .number(10))
    for arguments: [String] in [[], ["0"], ["-1"], ["2.5"], ["up"], ["left"], ["right"], ["prev", "2"], ["next", "2"]] {
        #expect(DesktopCommand(arguments: arguments[...]) == nil)
    }
}

@Test func desktopSelectionUsesTheDisplayOrderIncludingFullscreenSpaces() {
    let order: [[String: UInt64]] = [["id64": 10, "type": 0], ["id64": 99, "type": 4], ["id64": 20, "type": 0]]
    let middle: [String: Any] = ["Display Identifier": "second", "Current Space": ["id64": UInt64(99)], "Spaces": order]

    #expect(Spaces.destination(for: .previous, on: middle) == .init(id: 10, display: "second", steps: -1))
    #expect(Spaces.destination(for: .next, on: middle) == .init(id: 20, display: "second", steps: 1))
    #expect(Spaces.destination(for: .number(2), on: middle) == .init(id: 99, display: "second", steps: 0))
    #expect(Spaces.destination(for: .number(4), on: middle) == nil)

    let first: [String: Any] = ["Display Identifier": "second", "Current Space": ["id64": UInt64(10)], "Spaces": order]
    let last: [String: Any] = ["Display Identifier": "second", "Current Space": ["id64": UInt64(20)], "Spaces": order]
    #expect(Spaces.destination(for: .previous, on: first) == .init(id: 10, display: "second", steps: 0))
    #expect(Spaces.destination(for: .next, on: last) == .init(id: 20, display: "second", steps: 0))
    #expect(Spaces.destination(for: .number(3), on: first) == .init(id: 20, display: "second", steps: 2))
    #expect(Spaces.destination(for: .number(1), on: last) == .init(id: 10, display: "second", steps: -2))
}

@Test func singleSpaceHasNoDirectionalTransitions() {
    let display: [String: Any] = ["Display Identifier": "Main", "Current Space": ["id64": UInt64(7)], "Spaces": [["id64": UInt64(7)]]]
    for direction in [SpaceSelection.previous, .next] {
        #expect(Spaces.destination(for: direction, on: display) == .init(id: 7, display: "Main", steps: 0))
    }
    #expect(Spaces.destination(for: .number(2), on: display) == nil)
}

@Test func desktopNavigationRequiresCurrentSpaceAndCompleteOrder() {
    var display: [String: Any] = ["Display Identifier": "Main", "Spaces": [["id64": UInt64(7)]]]
    for direction in [SpaceSelection.previous, .next] {
        #expect(Spaces.destination(for: direction, on: display) == nil)
    }
    display["Current Space"] = ["id64": UInt64(8)]
    for direction in [SpaceSelection.previous, .next] {
        #expect(Spaces.destination(for: direction, on: display) == nil)
    }
    display["Spaces"] = [["id64": UInt64(7)], [:], ["id64": UInt64(8)]]
    #expect(Spaces.destination(for: .number(2), on: display) == nil)
    #expect(Spaces.destination(for: .previous, on: display) == nil)
    #expect(Spaces.desktopNumbers(from: [display]) == [7: 1, 8: 3])
}

@Test func desktopMovesUseWindowSpaceAndSkipFullscreenWithoutRenumbering() throws {
    func display(_ current: UInt64, _ order: [UInt64]) -> [String: Any] {
        [
            "Display Identifier": "second", "Current Space": ["id64": current],
            "Spaces": order.map { ["id64": $0 as Any, "type": $0 == 99 ? 4 : 0] as [String: Any] },
        ]
    }
    let displays = [display(1, [1, 2]), display(10, [10, 99, 20])]
    #expect(try Spaces.moveDestination(.selection(.next), from: 10, in: displays) == .init(id: 20, display: "second", steps: 2))
    #expect(try Spaces.moveDestination(.selection(.previous), from: 10, in: displays).steps == 0)
    #expect(try Spaces.moveDestination(.selection(.number(3)), from: 10, in: displays).id == 20)
    #expect(throws: WinchError.self) { try Spaces.moveDestination(.selection(.number(2)), from: 10, in: displays) }
    #expect(throws: WinchError.self) { try Spaces.moveDestination(.selection(.number(4)), from: 10, in: displays) }
    #expect(throws: WinchError.self) { try Spaces.moveDestination(.selection(.next), from: 99, in: [display(99, [99, 20])]) }
    let last = [display(20, [10, 99, 20, 99])]
    #expect(try Spaces.moveDestination(.selection(.previous), from: 20, in: last).steps == -2)
    #expect(try Spaces.moveDestination(.selection(.next), from: 20, in: last).steps == 0)
    #expect(try Spaces.moveDestination(.restore(10), from: 20, in: [display(20, [20, 10])]).steps == 1)
    #expect(throws: WinchError.self) { try Spaces.moveDestination(.restore(10), from: 20, in: [display(20, [20])]) }
}

@Test func desktopLastTogglesBySpaceIDAcrossInvocationsAndReordering() throws {
    #expect(DesktopCommand(arguments: ["last"])?.selection == .last)
    #expect(WindowCommand(arguments: ["move", "desktop", "last"]) == nil)
    let name = "/winch-test-\(UUID().uuidString.prefix(16))"
    defer { _ = shm_unlink(name) }
    func open() throws -> DesktopHistory {
        DesktopHistory(store: try SharedSessionRecord(name: name))
    }
    func display(_ current: UInt64, _ order: [UInt64]) -> [String: Any] {
        [
            "Display Identifier": "A", "Current Space": ["id64": current],
            "Spaces": order.map { ["id64": $0 as Any, "type": $0 == 99 ? 4 : 0] as [String: Any] },
        ]
    }
    let right = display(30, [99, 10, 20, 30])
    let history = try open()
    #expect(Spaces.destination(for: .last, on: right, history: history.load())?.steps == 0)
    history.record(99, on: "A")
    history.record(20, on: "B")
    let previous = try open().load()
    #expect(Spaces.destination(for: .last, on: right, history: previous) == .init(id: 99, display: "A", steps: -3))
    #expect(Spaces.destination(for: .last, on: display(30, [10, 20, 30]), history: previous)?.steps == 0)
    #expect(Spaces.destination(for: .last, on: display(99, [99, 10, 20, 30]), history: previous)?.steps == 0)
    try open().record(30, on: "A")
    let reordered = display(99, [10, 99, 20, 30])
    #expect(Spaces.destination(for: .last, on: reordered, history: history.load()) == .init(id: 30, display: "A", steps: 2))
    #expect(history.load()["B"] == 20)
}
