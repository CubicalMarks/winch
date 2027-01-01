import CoreGraphics
import Foundation
import Testing

@testable import Winch
@testable import WinchCLI

extension SnapCommand {
    func frame(in bounds: CGRect, from original: CGRect? = nil) -> CGRect? {
        target(in: bounds, from: original, for: nil, history: WindowHistory(), desktopID: nil)?.frame
    }
}

extension WindowHistory {
    fileprivate mutating func snap(
        _ command: SnapCommand, in bounds: CGRect, from original: CGRect? = nil,
        for window: WindowIdentity = WindowIdentity(pid: 1, id: 1, launchedAt: .distantPast),
        desktopID: UInt64 = 1, applied: CGRect? = nil, now: Date = Date()
    ) throws -> CGRect {
        let current = original ?? snapCycle(for: window)?.applied ?? bounds
        let next = try #require(command.target(in: bounds, from: current, for: window, history: self, desktopID: desktopID))
        recordSnapCycle(
            .init(
                window: window, command: command.settings, bounds: bounds,
                fraction: next.fraction, applied: applied ?? next.frame, desktopID: desktopID, now: now), from: current)
        return next.frame
    }
}

@Test(arguments: [
    ("left", CGRect(x: -401, y: 24, width: 400, height: 601)),
    ("center", CGRect(x: -200.5, y: 24, width: 400, height: 601)),
    ("right", CGRect(x: -1, y: 24, width: 401, height: 601)),
    ("up", CGRect(x: -401, y: 24, width: 801, height: 300)),
    ("down", CGRect(x: -401, y: 324, width: 801, height: 301)),
    ("topLeft", CGRect(x: -401, y: 24, width: 400, height: 300)),
    ("topRight", CGRect(x: -1, y: 24, width: 401, height: 300)),
    ("bottomLeft", CGRect(x: -401, y: 324, width: 400, height: 301)),
    ("bottomRight", CGRect(x: -1, y: 324, width: 401, height: 301)),
    ("fill", CGRect(x: -401, y: 24, width: 801, height: 601)),
])
func snapsToTheRequestedRegion(_ placement: String, _ expected: CGRect) throws {
    let bounds = CGRect(x: -401, y: 24, width: 801, height: 601)
    let command = try #require(SnapCommand(arguments: [placement]))
    #expect(WindowCommand(arguments: ["snap", placement]) == .snap(command))
    #expect(command.frame(in: bounds) == expected)
}

@Test(arguments: [
    ["snap", "left", "--smart"], ["snap", "left", "--cycle"], ["snap", "left", "--gap", "5"],
    ["snap", "fill", "-smart"], ["snap", "center", "-smart"], ["snap", "bottomLeft", "-smart"],
    ["snap", "left", "-smart", "-smart"],
    ["snap"], ["snap", "top"], ["snap", "right", "-step", "20"],
    ["snap", "left", "-cycle", "fifths"], ["snap", "fill", "-cycle"],
    ["snap", "topLeft", "-cycle", "thirds"], ["snap", "right", "-cycle", "-cycle"],
    ["snap", "left", "-fill"], ["snap", "center", "-fill"], ["snap", "right", "-fill"],
    ["snap", "topRight", "-fill"], ["snap", "fill", "-fill"], ["snap", "up", "-fill", "-fill"],
    ["snap", "left", "-gap"], ["snap", "left", "-gap", "-5"],
    ["snap", "right", "-gap", "1.5"], ["snap", "right", "-gap", "5", "-gap", "0"],
])
func rejectsInvalidSnapArguments(_ arguments: [String]) {
    #expect(WindowCommand(arguments: arguments) == nil)
}

@Test func parsesFocusLast() {
    #expect(WindowCommand(arguments: ["focus", "last"]) == .focus(.last))
    #expect(WindowCommand(arguments: ["focus", "last", "-visible"]) == .focus(.lastVisible))
    for args in [["focus", "left", "-visible"], ["focus", "last", "-visible", "-visible"], ["swap", "last", "-visible"]] {
        #expect(WindowCommand(arguments: args) == nil)
    }
}

@Test(arguments: [
    (["left", "-cycle"], [600.0, 800.0, 900.0, 300.0, 400.0]),
    (["right", "-cycle", "all"], [600.0, 800.0, 900.0, 300.0, 400.0]),
    (["up", "-cycle", "thirds"], [600.0, 800.0, 400.0]),
    (["down", "-cycle", "fourths"], [600.0, 900.0, 300.0]),
])
func cyclesThroughSizesAndWraps(_ arguments: [String], _ sizes: [CGFloat]) throws {
    let command = try #require(SnapCommand(arguments: arguments[...]))
    let bounds = CGRect(x: -1200, y: 30, width: 1200, height: 1200)
    var history = WindowHistory()
    for size in sizes + sizes.prefix(1) {
        let target = try history.snap(command, in: bounds)
        switch arguments[0] {
        case "left": #expect(target.width == size && target.minX == bounds.minX)
        case "right": #expect(target.width == size && target.maxX == bounds.maxX)
        case "up": #expect(target.height == size && target.minY == bounds.minY)
        default: #expect(target.height == size && target.maxY == bounds.maxY)
        }
    }
}

@Test func sharesTheGapBetweenTilesAndLeavesTheTopEdgeFlush() throws {
    let bounds = CGRect(x: -401, y: 24, width: 801, height: 601)
    let topLeft = try #require(SnapCommand(arguments: ["topLeft", "-gap", "11"]))
    let topRight = try #require(SnapCommand(arguments: ["topRight", "-gap", "11"]))
    let bottomLeft = try #require(SnapCommand(arguments: ["bottomLeft", "-gap", "11"]))
    let fill = try #require(SnapCommand(arguments: ["fill", "-gap", "11"]))

    let left = try #require(topLeft.frame(in: bounds))
    let right = try #require(topRight.frame(in: bounds))
    let bottom = try #require(bottomLeft.frame(in: bounds))
    #expect(right.minX - left.maxX == 11)
    #expect(bottom.minY - left.maxY == 11)
    #expect(left.minX - bounds.minX == 11)
    #expect(left.minY == bounds.minY)
    #expect(right.minY == bounds.minY)
    #expect(bounds.maxX - right.maxX == 11)
    #expect(bounds.maxY - bottom.maxY == 11)
    #expect(fill.frame(in: bounds) == CGRect(x: -390, y: 24, width: 779, height: 590))
}

@Test(arguments: ["left", "center", "right", "up", "down"])
func onlyRecordedSnapsAdvanceTheCycle(_ side: String) throws {
    let command = try #require(SnapCommand(arguments: [side, "-cycle", "-gap", "8"]))
    let bounds = CGRect(x: 0, y: 24, width: 1200, height: 900)
    let half = try #require(command.frame(in: bounds))
    var history = WindowHistory()
    #expect(try history.snap(command, in: bounds, from: half) == half)
    let larger = try history.snap(command, in: bounds)
    #expect(larger != half)
    let moved = larger.offsetBy(dx: 1, dy: 1)
    #expect(try history.snap(command, in: bounds, from: moved) == command.frame(in: bounds, from: moved))
}

@Test func rejectsAGapThatLeavesNoRoomForASnapRegion() throws {
    let command = try #require(SnapCommand(arguments: ["left", "-cycle", "fourths", "-gap", "80"]))
    #expect(command.frame(in: CGRect(x: 0, y: 0, width: 400, height: 500)) == nil)
}

@Test func comparesRestoredFramesByTheirEdges() {
    let requested = CGRect(x: 120.5, y: 80.5, width: 601, height: 399)
    #expect(framesMatch(requested, CGRect(x: 121, y: 81, width: 600, height: 399)))
    #expect(!framesMatch(requested, CGRect(x: 121, y: 81, width: 630, height: 399)))
    #expect(!framesMatch(requested, CGRect(x: 125, y: 81, width: 600, height: 399)))
}

@Test func cyclesCenteredWidthsWithAGapAndKeepsTheMidpoint() throws {
    let command = try #require(SnapCommand(arguments: ["center", "-cycle", "thirds", "-gap", "11"]))
    let bounds = CGRect(x: -401, y: 24, width: 801, height: 601)
    var history = WindowHistory()

    for width: CGFloat in [389, 523, 256, 389] {
        let frame = try history.snap(command, in: bounds)
        #expect(frame.width == width)
        #expect(frame.midX == bounds.midX)
        #expect(frame.minY == bounds.minY)
        #expect(bounds.maxY - frame.maxY == 11)
    }
}

@Test(arguments: ["up", "down"])
func verticalCycleKeepsTheWidthRoundedByTheApp(_ placement: String) throws {
    let command = try #require(SnapCommand(arguments: [placement, "-cycle"]))
    let bounds = CGRect(x: 0, y: 24, width: 800, height: 1200)
    let column = CGRect(x: 50, y: 24, width: 599, height: 900)
    let clamped = CGRect(x: 50, y: placement == "up" ? 24 : 524, width: 600, height: 700)
    var history = WindowHistory()
    _ = try history.snap(command, in: bounds, from: column, applied: clamped)
    let next = try history.snap(command, in: bounds)
    #expect(next.height == 800 && next.width == 600)
}

@Test(arguments: [("left", "up", "topLeft"), ("right", "down", "bottomRight")])
func verticalSnapsPreserveHorizontalGaps(_ side: String, _ direction: String, _ corner: String) throws {
    let bounds = CGRect(x: -401, y: 24, width: 801, height: 601)
    let horizontal = try #require(SnapCommand(arguments: [side, "-gap", "11"]))
    let vertical = try #require(SnapCommand(arguments: [direction, "-gap", "11"]))
    let cycle = try #require(SnapCommand(arguments: [direction, "-cycle", "-gap", "11"]))
    let combined = try #require(SnapCommand(arguments: [corner, "-gap", "11"]))
    let column = try #require(horizontal.frame(in: bounds))
    let half = try #require(vertical.frame(in: bounds, from: column))
    #expect(half == combined.frame(in: bounds))
    #expect(vertical.frame(in: bounds, from: half) == half)
    var history = WindowHistory()
    #expect(try history.snap(cycle, in: bounds, from: half) == half)
    let next = try history.snap(cycle, in: bounds)
    #expect(next.height > half.height)
    #expect(next.minX == column.minX)
    #expect(next.width == column.width)
}

@Test(arguments: ["up", "down"])
func verticalFillSpansTheDisplayAndCyclesWithinMargins(_ placement: String) throws {
    let bounds = CGRect(x: -801, y: 24, width: 801, height: 1200)
    let column = CGRect(x: -600, y: 24, width: 320, height: 1200)
    let plain = try #require(SnapCommand(arguments: [placement, "-fill"]))
    #expect(plain.frame(in: bounds, from: column) == CGRect(x: -801, y: placement == "up" ? 24 : 624, width: 801, height: 600))

    let cycle = try #require(SnapCommand(arguments: [placement, "-cycle", "-fill", "-gap", "12"]))
    let narrow = try #require(SnapCommand(arguments: [placement, "-gap", "12", "-cycle"]))
    let halfColumn = try #require(narrow.frame(in: bounds, from: column))
    var history = WindowHistory()
    var current = halfColumn
    for height: CGFloat in [600, 800, 900, 300, 400, 600] {
        let target = try history.snap(cycle, in: bounds, from: current)
        let y = placement == "up" ? bounds.minY : bounds.maxY - height + 6
        #expect(target == CGRect(x: -789, y: y, width: 777, height: height - (placement == "up" ? 6 : 18)))
        current = target
    }
    #expect(cycle.frame(in: CGRect(x: 0, y: 0, width: 24, height: 1200), from: column) == nil)
    #expect(narrow.settings != cycle.settings)
    let saved = try JSONEncoder().encode(cycle.settings)
    #expect(try JSONDecoder().decode(SnapSettings.self, from: saved) == cycle.settings)
}

@Test func snapSettingsWithoutFillStillDecode() throws {
    let saved = Data(#"{"placement":"left","cycle":"all","gap":8}"#.utf8)
    let command = try #require(SnapCommand(arguments: ["left", "-cycle", "-gap", "8"]))
    #expect(try JSONDecoder().decode(SnapSettings.self, from: saved) == command.settings)
}

@Test(arguments: [("left", "right"), ("right", "left"), ("up", "down"), ("down", "up")])
func onlyANewerChangedSplitInterruptsCycling(_ side: String, _ opposite: String) throws {
    let a = WindowIdentity(pid: 1, id: 1, launchedAt: .distantPast)
    let b = WindowIdentity(pid: 2, id: 2, launchedAt: .distantPast)
    let bounds = CGRect(x: -301, y: 24, width: 1201, height: 901)
    let first = try #require(SnapCommand(arguments: [side, "-smart", "-cycle", "-gap", "11"]))
    let second = try #require(SnapCommand(arguments: [opposite, "-smart", "-cycle", "-gap", "11"]))
    let time = Date(timeIntervalSince1970: 12345)  // Old splits still match and cycle.
    var history = WindowHistory()
    _ = try history.snap(first, in: bounds, for: a, now: time)
    let twoThirds = try history.snap(first, in: bounds, for: a, now: time.addingTimeInterval(1))
    let third = try history.snap(second, in: bounds, for: b, now: time.addingTimeInterval(2))
    switch side {
    case "left": #expect(third.minX - twoThirds.maxX == 11)
    case "right": #expect(twoThirds.minX - third.maxX == 11)
    case "up": #expect(third.minY - twoThirds.maxY == 11)
    default: #expect(twoThirds.minY - third.maxY == 11)
    }
    // An unchanged split lets A advance. B then picks up the new complement once.
    _ = try history.snap(first, in: bounds, for: a, now: time.addingTimeInterval(3))
    #expect(history.snapCycle(for: a)?.fraction == .threeQuarters)
    _ = try history.snap(second, in: bounds, for: b, now: time.addingTimeInterval(4))
    #expect(history.snapCycle(for: b)?.fraction == .quarter)
    #expect(try history.snap(second, in: bounds, for: b) == third)
    #expect(try history.snap(second, in: bounds, for: b) == second.frame(in: bounds))
}

@Test func changingDesktopStartsWithTheLocalSplitEvenAtTheSameFrame() throws {
    let a = WindowIdentity(pid: 1, id: 1, launchedAt: .distantPast)
    let b = WindowIdentity(pid: 1, id: 2, launchedAt: .distantPast)
    let bounds = CGRect(x: 0, y: 0, width: 1200, height: 900)
    let left = try #require(SnapCommand(arguments: ["left", "-cycle"]))
    let right = try #require(SnapCommand(arguments: ["right", "-smart", "-cycle"]))
    var history = WindowHistory()
    _ = try history.snap(left, in: bounds, for: a)
    _ = try history.snap(left, in: bounds, for: a)
    #expect(try history.snap(right, in: bounds, for: b, desktopID: 2).width == 600)
    #expect(try history.snap(right, in: bounds, for: b, desktopID: 1).width == 400)
}

@Test func smartSnapRemembersEachSideAndRespectsThePreset() throws {
    let a = WindowIdentity(pid: 1, id: 1, launchedAt: .distantPast)
    let b = WindowIdentity(pid: 1, id: 2, launchedAt: .distantPast)
    let bounds = CGRect(x: 0, y: 0, width: 1200, height: 900)
    let left = try #require(SnapCommand(arguments: ["left", "-cycle"]))
    let up = try #require(SnapCommand(arguments: ["up"]))
    let right = try #require(SnapCommand(arguments: ["right", "-smart"]))
    let thirds = try #require(SnapCommand(arguments: ["right", "-smart", "-cycle", "thirds"]))
    var history = WindowHistory()
    for _ in 1...3 { _ = try history.snap(left, in: bounds, for: a) }
    _ = try history.snap(up, in: bounds, for: a)
    #expect(try history.snap(thirds, in: bounds, for: b).width == 600)
    #expect(try history.snap(right, in: bounds, for: b).width == 300)
    #expect(try history.snap(right, in: bounds, for: b).width == 300)
    #expect(try history.snap(right, in: bounds, for: a).width == 600)
}

@Test(arguments: [("left", "right"), ("right", "left"), ("up", "down"), ("down", "up")])
func crossingToTheOppositeSideClearsOnlyThatWindowsSplit(_ side: String, _ opposite: String) throws {
    let a = WindowIdentity(pid: 1, id: 1, launchedAt: .distantPast)
    let b = WindowIdentity(pid: 1, id: 2, launchedAt: .distantPast)
    let bounds = CGRect(x: 0, y: 0, width: 1200, height: 900)
    let first = try #require(SnapCommand(arguments: [side, "-cycle"]))
    let second = try #require(SnapCommand(arguments: [opposite, "-smart"]))
    var history = WindowHistory()
    for _ in 1...2 { _ = try history.snap(first, in: bounds, for: a) }
    _ = try history.snap(second, in: bounds, for: a)
    _ = try history.snap(second, in: bounds, for: b)
    #expect(history.snapCycle(for: b)?.fraction == .half)

    _ = try history.snap(first, in: bounds, for: a)
    #expect(history.lastSnap(second.settings.placement, on: 1, in: bounds)?.window == b)
}

@Test func closedWindowDoesNotSetTheStartingSizeOrInterruptCycling() throws {
    let older = WindowIdentity(pid: 1, id: 1, launchedAt: .distantPast)
    let closed = WindowIdentity(pid: 1, id: 2, launchedAt: .distantPast)
    let current = WindowIdentity(pid: 1, id: 3, launchedAt: .distantPast)
    let bounds = CGRect(x: 0, y: 0, width: 1200, height: 900)
    let left = try #require(SnapCommand(arguments: ["left", "-cycle"]))
    let right = try #require(SnapCommand(arguments: ["right", "-smart", "-cycle"]))
    var history = WindowHistory()
    for window in [older, closed] {
        for _ in 1...2 { _ = try history.snap(left, in: bounds, for: window) }
    }
    func next(from frame: CGRect) -> SnapSettings.Fraction? {
        right.target(in: bounds, from: frame, for: current, history: history, desktopID: 1, isOpen: { $0 != closed })?.fraction
    }
    #expect(next(from: bounds) == .half)
    let third = try history.snap(right, in: bounds, for: current)
    #expect(third.width == 400)
    let half = try history.snap(right, in: bounds, for: current)
    _ = try history.snap(left, in: bounds, for: closed, now: .distantFuture)
    #expect(next(from: half) == .twoThirds)
}
