import CoreGraphics
import Darwin
import Foundation
import Testing

@testable import Winch
@testable import WinchCLI
@testable import WinchHotkey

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
    defer { unlink(path) }
    try #require(flock(lock, LOCK_EX) == 0)
    var writes = 0
    #expect(throws: WinchError.self) {
        try Desktop.withWindowLock(at: path, waitForLock: .milliseconds(5)) { writes += 1 }
    }
    #expect(writes == 0)

    // The test blocks the main actor while other tests can occupy the shared queue.
    Thread.detachNewThread {
        Thread.sleep(forTimeInterval: 0.01)
        close(lock)
    }
    try Desktop.withWindowLock(at: path, waitForLock: .seconds(1)) { writes += 1 }
    #expect(writes == 1)
}

@Test func overlappingDesktopCommandsWaitForTheTransitionLock() throws {
    let path = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString).path
    let lock = open(path, O_CREAT | O_EXCL | O_RDWR, S_IRUSR | S_IWUSR)
    try #require(lock >= 0)
    defer { unlink(path) }
    try #require(flock(lock, LOCK_EX) == 0)
    #expect(throws: WinchError.self) {
        try Spaces.withTransitionLock(at: path, waitForLock: .milliseconds(5)) { Issue.record("Ran without the lock") }
    }

    // Release only after the timeout check, independently of the shared test queue.
    Thread.detachNewThread {
        Thread.sleep(forTimeInterval: 0.01)
        close(lock)
    }
    var ran = false
    try Spaces.withTransitionLock(at: path) { ran = true }
    #expect(ran)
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
    for (start, target, order) in [(10, 30, [20, 30]), (30, 10, [20, 10])] {
        let source = UInt64(start)
        let regular = [display(source, [10, 20, 30])]
        let destination = try Spaces.moveDestination(.restore(UInt64(target)), from: source, in: regular)
        #expect(try Spaces.shortcutRoute(from: source, to: destination, in: regular).map(\.id) == order.map(UInt64.init))
        let fullscreen = [display(source, [10, 99, 30])]
        #expect(Spaces.numberedShortcut(for: destination, in: fullscreen) == (target == 30 ? 119 : 118))
        #expect(throws: WinchError.self) { try Spaces.shortcutRoute(from: source, to: destination, in: fullscreen) }
    }
    let displays = [display(1, [1, 2]), display(10, [10, 99, 20])]
    let next = try Spaces.moveDestination(.selection(.next), from: 10, in: displays)
    #expect(next == .init(id: 20, display: "second", steps: 2))
    #expect(Spaces.numberedShortcut(for: next, in: displays) == nil)
    let many = [display(1, Array(1...17))]
    for (number, expected) in [(2, nil), (16, UInt32(133)), (17, nil)] {
        let target = try Spaces.moveDestination(.selection(.number(number)), from: 1, in: many)
        #expect(Spaces.numberedShortcut(for: target, in: many) == expected)
    }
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

@Test func dockSwipeEncodesBothDirectionsWithoutPostingEvents() throws {
    typealias CopyHID = @convention(c) (CGEvent) -> Unmanaged<CFTypeRef>?
    typealias Phase = @convention(c) (CFTypeRef) -> UInt32
    typealias Value = @convention(c) (CFTypeRef, UInt32) -> Double
    let sky = try #require(SkyLight())
    let copy = try #require(sky.symbol("CGEventCopyIOHIDEvent", CopyHID.self))
    let phase = try #require(sky.symbol("IOHIDEventGetPhase", Phase.self))
    let value = try #require(sky.symbol("IOHIDEventGetDoubleValue", Value.self))
    for (next, natural, sign) in [(true, true, -1.0), (false, true, 1.0), (true, false, 1.0), (false, false, -1.0)] {
        let (start, end) = try #require(sky.hidSwipe(next: next, natural: natural))
        #expect(start.type.rawValue == 30 && end.type.rawValue == 30)
        let began = try #require(copy(start)?.takeRetainedValue())
        let ended = try #require(copy(end)?.takeRetainedValue())
        #expect(phase(began) == 1 && phase(ended) == 4)
        let expectedProgress = sign / 65_536.0
        #expect(value(began, 23 << 16 | 2) == expectedProgress)
        #expect(value(ended, 23 << 16 | 2) == expectedProgress)
    }
}

@Test func onlyDefaultDesktopBindingsCanBeTemporarilyEnabled() throws {
    let third = DesktopShortcut.numbered(id: 120, key: 20, flags: .maskControl)
    #expect(third.isDefaultNumbered)
    #expect(DesktopShortcut.numbered(id: 127, key: 29, flags: .maskControl).isDefaultNumbered)
    #expect(DesktopShortcut.numbered(id: 128, key: 18, flags: [.maskControl, .maskAlternate]).isDefaultNumbered)
    #expect(!DesktopShortcut.numbered(id: 128, key: 18, flags: .maskControl).isDefaultNumbered)
    #expect(!DesktopShortcut.numbered(id: 120, key: 13, flags: .maskCommand).isDefaultNumbered)
    #expect(!DesktopShortcut.numbered(id: 120, key: 19, flags: .maskControl).isDefaultNumbered)
    let events = try #require(third.keys())
    #expect(events.map { $0.getIntegerValueField(.keyboardEventKeycode) } == [20, 20])
    #expect(events.map(\.flags) == [.maskControl, .maskControl])
}

@Test(arguments: [false, true], [false, true])
func shortcutCleanupPreservesMoveResult(moveFails: Bool, cleanupFails: Bool) {
    var writes: [Bool] = []
    var warned = false
    do {
        try DesktopShortcut.temporarilyEnable(
            set: {
                writes.append($0)
                return $0 || !cleanupFails
            },
            enabled: { writes.last == true }, warn: { warned = true },
            perform: { (active) throws(WinchError) in
                #expect(active)
                if moveFails { throw WinchError.windowGone }
            })
        #expect(!moveFails)
    } catch {
        #expect(moveFails && error.message == WinchError.windowGone.message)
    }
    #expect(writes == [true, false])
    #expect(warned == cleanupFails)
}

@Test func desktopShortcutRequiresControlAndSendsArrowFlags() throws {
    for next in [false, true] {
        let shortcut = DesktopShortcut.adjacent(next: next)
        let code: CGKeyCode = next ? 124 : 123
        #expect(shortcut.matchesArrow(key: code, flags: .maskControl))
        #expect(!shortcut.matchesArrow(key: code, flags: [.maskControl, .maskShift]))
        #expect(!shortcut.matchesArrow(key: 0, flags: .maskControl))
        let events = try #require(shortcut.keys())
        #expect(events.map(\.type) == [.keyDown, .keyUp])
        #expect(events.map { $0.getIntegerValueField(.keyboardEventKeycode) } == [Int64(code), Int64(code)])
        let arrow: CGEventFlags = [.maskControl, .maskNumericPad, .maskSecondaryFn]
        #expect(events.map(\.flags) == [arrow, arrow])
    }
}

@Test(arguments: [false, true])
func dockCarryKeepsOriginalWindowAcrossStepsAndReleasesOnExit(fails: Bool) {
    let window = WindowIdentity(pid: 100, id: 42, launchedAt: .distantPast)
    let route = [2, 3].map { Spaces.Destination(id: UInt64($0), display: "Main", steps: 1) }
    var messages: [String] = []
    let carry = DockCarry { messages.append("\($0):\($1)") }
    #expect(throws: WinchError.self) { try carry.move(window, from: 1, through: route, focused: nil) { _, _ in } }
    #expect(messages.isEmpty)
    do {
        try carry.move(window, from: 1, through: route, focused: window) { (current, step) throws(WinchError) in
            messages.append("\(current)->\(step.id)")
            if fails && step.id == 3 { throw WinchError.windowGone }
        }
        #expect(!fails)
    } catch {
        #expect(fails)
    }
    #expect(messages == ["2:0", "1:42", "1->2", "2->3", "2:42"])
}

@Test func desktopShortcutPassesThroughWithoutLosingHeldArrow() throws {
    let held = Hotkey(keyCode: 124, modifiers: [.maskControl, .maskAlternate, .maskCommand])
    let control = Hotkey(keyCode: 124, modifiers: .maskControl)
    var presses = HotkeyPresses(bindings: [held: "move", control: "other"])
    #expect(presses.keyDown(held, isRepeat: false) == .run("move"))
    for event in try #require(DesktopShortcut.adjacent(next: true).keys()) {
        #expect(presses.decision(for: event, key: control, isRepeat: false) == .pass)
    }
    #expect(presses.keyDown(held, isRepeat: true) == .run("move"))
    #expect(presses.keyUp(held.keyCode) == .consume)
}
