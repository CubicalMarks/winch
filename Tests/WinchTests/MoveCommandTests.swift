import CoreGraphics
import Testing

@testable import Winch
@testable import WinchCLI

@Test func parsesMoveWithDefaultAndExplicitSteps() {
    #expect(WindowCommand(arguments: ["move", "left"]) == .move(MoveCommand(direction: .left, step: 10)))
    #expect(
        WindowCommand(arguments: ["move", "down", "-step", "25"])
            == .move(MoveCommand(direction: .down, step: 25)))
    #expect(
        WindowCommand(arguments: ["move", "down", "--step", "25"])
            == .move(MoveCommand(direction: .down, step: 25)))
    #expect(
        WindowCommand(arguments: ["move", "right", "-step", "40", "-force"])
            == .move(MoveCommand(direction: .right, step: 40, force: true)))
    #expect(
        WindowCommand(arguments: ["move", "up", "-force"])
            == .move(MoveCommand(direction: .up, step: 10, force: true)))
    #expect(
        WindowCommand(arguments: ["move", "up", "--force", "--step", "20"])
            == .move(MoveCommand(direction: .up, step: 20, force: true)))
}

@Test(arguments: [
    ["move"], ["move", "diagonal"], ["move", "up", "-step"],
    ["move", "center", "-step", "20"], ["move", "center", "-force"],
    ["move", "edge"], ["move", "edge", "center"],
    ["move", "edge", "left", "-force"], ["move", "edge", "down", "-step", "20"],
    ["move", "down", "-step", "0"], ["move", "left", "-step", "-10"],
    ["move", "right", "-step", "3.5"], ["move", "left", "-step", "10", "extra"],
    ["move", "left", "-force", "-force"], ["move", "left", "-step", "-force", "10"],
])
func rejectsInvalidMoveArguments(_ arguments: [String]) {
    #expect(WindowCommand(arguments: arguments) == nil)
}

@Test(arguments: [
    (Direction.left, CGPoint(x: -1200, y: 120)),
    (.right, CGPoint(x: -50, y: 120)),
    (.up, CGPoint(x: -900, y: -76)),
    (.down, CGPoint(x: -900, y: 449)),
])
func movesFlushToTheUsableDisplayEdge(_ direction: Direction, _ expected: CGPoint) {
    let bounds = CGRect(x: -1200, y: -76, width: 1400, height: 900)
    let original = CGRect(x: -900, y: 120, width: 250, height: 375)
    let move = MoveCommand.edge(direction)

    #expect(WindowCommand(arguments: ["move", "edge", direction.rawValue]) == .move(move))
    #expect(move.position(from: original, within: bounds) == expected)
    #expect(move.position(from: CGRect(origin: expected, size: original.size), within: bounds) == expected)
    #expect(move.position(from: original) == nil)
}

@Test func parsesSummonWithoutArguments() {
    #expect(WindowCommand(arguments: ["summon"]) == .move(.summon))
    #expect(WindowCommand(arguments: ["summon", "right"]) == nil)
    #expect(WindowCommand(arguments: ["move", "summon"]) == nil)
}

@Test(arguments: [
    (Direction.left, CGPoint(x: -110, y: -200)),
    (.right, CGPoint(x: -90, y: -200)),
    (.up, CGPoint(x: -100, y: -210)),
    (.down, CGPoint(x: -100, y: -190)),
])
func movesOnlyAlongTheRequestedAxis(_ direction: Direction, _ expected: CGPoint) {
    let move = MoveCommand(direction: direction, step: 10)
    let frame = CGRect(x: -100, y: -200, width: 400, height: 300)
    #expect(move.position(from: frame) == expected)
}

@Test(arguments: [
    (Direction.left, CGPoint(x: -190, y: 30), CGPoint(x: -200, y: 30)),
    (.right, CGPoint(x: 290, y: 25), CGPoint(x: 300, y: 25)),
    (.up, CGPoint(x: 10, y: -90), CGPoint(x: 10, y: -100)),
    (.down, CGPoint(x: 0, y: 290), CGPoint(x: 0, y: 300)),
])
func stopsAtTheDisplayEdge(_ direction: Direction, _ origin: CGPoint, _ expected: CGPoint) {
    let move = MoveCommand(direction: direction, step: 40)
    let bounds = CGRect(x: -200, y: -100, width: 600, height: 500)
    let frame = CGRect(origin: origin, size: CGSize(width: 100, height: 100))

    #expect(move.position(from: frame, within: bounds) == expected)
    let atEdge = CGRect(origin: expected, size: frame.size)
    #expect(move.position(from: atEdge, within: bounds) == expected)
}

@Test func forceAllowsCrossingTheDisplayEdge() {
    let move = MoveCommand(direction: .right, step: 40, force: true)
    let bounds = CGRect(x: 0, y: 0, width: 400, height: 400)
    let frame = CGRect(x: 290, y: 100, width: 100, height: 100)

    #expect(move.position(from: frame, within: bounds) == CGPoint(x: 330, y: 100))
}

@Test func anOverhangingWindowCanMoveInwardWithoutReversingDirection() {
    let bounds = CGRect(x: 0, y: 0, width: 400, height: 400)
    let frame = CGRect(x: -30, y: 100, width: 100, height: 100)
    let outward = MoveCommand(direction: .left, step: 10)
    let inward = MoveCommand(direction: .right, step: 10)

    #expect(outward.position(from: frame, within: bounds) == frame.origin)
    #expect(inward.position(from: frame, within: bounds) == CGPoint(x: -20, y: 100))
}

@Test func movesTheWindowToTheCenterOfTheUsableDisplay() throws {
    let move = try #require(MoveCommand(arguments: ["center"]))
    #expect(WindowCommand(arguments: ["move", "center"]) == .move(move))
    let bounds = CGRect(x: -1600, y: 48, width: 1201, height: 900)
    let original = CGRect(x: -1550, y: 67, width: 400, height: 301)
    let position = try #require(move.position(from: original, within: bounds))
    let centered = CGRect(origin: position, size: original.size)

    #expect(centered.midX == bounds.midX)
    #expect(centered.midY == bounds.midY)
    #expect(move.position(from: centered, within: bounds) == centered.origin)
    #expect(move.position(from: original) == nil)
}

@Test(arguments: [CGPoint(x: 100, y: 250), CGPoint(x: -650, y: -400)])
func summonsTheWindowToThePointer(_ pointer: CGPoint) {
    let original = CGRect(x: 350, y: 120, width: 400, height: 300)
    let bounds = CGRect(x: 0, y: 24, width: 1440, height: 900)
    let expected = CGPoint(x: pointer.x - 200, y: pointer.y - 150)

    #expect(MoveCommand.summon.position(from: original, within: bounds, pointer: pointer) == expected)
    #expect(MoveCommand.center.position(from: original, within: bounds, pointer: pointer) == CGPoint(x: 520, y: 324))
    #expect(MoveCommand.summon.position(from: original, within: bounds) == nil)
}
