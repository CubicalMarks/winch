import CoreGraphics
import Testing
@testable import WindowFocus

@Test func parsesMoveWithDefaultAndExplicitSteps() {
    #expect(WindowCommand(arguments: ["move", "left"]) == .move(WindowMove(direction: .left, step: 10)))
    #expect(WindowCommand(arguments: ["move", "down", "-step", "25"])
        == .move(WindowMove(direction: .down, step: 25)))
    #expect(WindowCommand(arguments: ["move", "down", "--step", "25"])
        == .move(WindowMove(direction: .down, step: 25)))
    #expect(WindowCommand(arguments: ["move", "right", "-step", "40", "-force"])
        == .move(WindowMove(direction: .right, step: 40, force: true)))
    #expect(WindowCommand(arguments: ["move", "up", "-force"])
        == .move(WindowMove(direction: .up, step: 10, force: true)))
    #expect(WindowCommand(arguments: ["move", "up", "--force", "--step", "20"])
        == .move(WindowMove(direction: .up, step: 20, force: true)))
    #expect(WindowCommand(arguments: ["left"]) == .focus(.left))
}

@Test(arguments: [
    ["move"], ["move", "diagonal"], ["move", "up", "-step"],
    ["move", "down", "-step", "0"], ["move", "left", "-step", "-10"],
    ["move", "right", "-step", "3.5"], ["move", "left", "-step", "10", "extra"],
    ["move", "left", "-force", "-force"], ["move", "left", "-step", "-force", "10"],
])
func rejectsInvalidMoveArguments(_ arguments: [String]) {
    #expect(WindowCommand(arguments: arguments) == nil)
}

@Test(arguments: [
    (Direction.left, CGPoint(x: -110, y: -200)),
    (.right, CGPoint(x: -90, y: -200)),
    (.up, CGPoint(x: -100, y: -210)),
    (.down, CGPoint(x: -100, y: -190)),
])
func movesOnlyAlongTheRequestedAxis(_ direction: Direction, _ expected: CGPoint) {
    let move = WindowMove(direction: direction, step: 10)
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
    let move = WindowMove(direction: direction, step: 40)
    let bounds = CGRect(x: -200, y: -100, width: 600, height: 500)
    let frame = CGRect(origin: origin, size: CGSize(width: 100, height: 100))

    #expect(move.position(from: frame, within: bounds) == expected)
    let atEdge = CGRect(origin: expected, size: frame.size)
    #expect(move.position(from: atEdge, within: bounds) == expected)
}

@Test func forceAllowsCrossingTheDisplayEdge() {
    let move = WindowMove(direction: .right, step: 40, force: true)
    let bounds = CGRect(x: 0, y: 0, width: 400, height: 400)
    let frame = CGRect(x: 290, y: 100, width: 100, height: 100)

    #expect(move.position(from: frame, within: bounds) == CGPoint(x: 330, y: 100))
}

@Test func anOverhangingWindowCanMoveInwardWithoutReversingDirection() {
    let bounds = CGRect(x: 0, y: 0, width: 400, height: 400)
    let frame = CGRect(x: -30, y: 100, width: 100, height: 100)
    let outward = WindowMove(direction: .left, step: 10)
    let inward = WindowMove(direction: .right, step: 10)

    #expect(outward.position(from: frame, within: bounds) == frame.origin)
    #expect(inward.position(from: frame, within: bounds) == CGPoint(x: -20, y: 100))
}
