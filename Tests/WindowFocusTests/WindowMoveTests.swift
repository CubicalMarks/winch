import CoreGraphics
import Testing
@testable import WindowFocus

@Test func parsesMoveWithDefaultAndExplicitSteps() {
    #expect(WindowCommand(arguments: ["move", "left"]) == .move(WindowMove(direction: .left, step: 10)))
    #expect(WindowCommand(arguments: ["move", "down", "-step", "25"])
        == .move(WindowMove(direction: .down, step: 25)))
    #expect(WindowCommand(arguments: ["move", "down", "--step", "25"])
        == .move(WindowMove(direction: .down, step: 25)))
    #expect(WindowCommand(arguments: ["left"]) == .focus(.left))
}

@Test(arguments: [
    ["move"], ["move", "diagonal"], ["move", "up", "-step"],
    ["move", "down", "-step", "0"], ["move", "left", "-step", "-10"],
    ["move", "right", "-step", "3.5"], ["move", "left", "-step", "10", "extra"],
])
func rejectsInvalidMoveArguments(_ arguments: [String]) {
    #expect(WindowCommand(arguments: arguments) == nil)
}

@Test(arguments: [
    (Direction.left, CGPoint(x: -105, y: -200)),
    (.right, CGPoint(x: -95, y: -200)),
    (.up, CGPoint(x: -100, y: -205)),
    (.down, CGPoint(x: -100, y: -195)),
])
func movesOnlyAlongTheRequestedAxis(_ direction: Direction, _ expected: CGPoint) {
    let move = WindowMove(direction: direction, step: 10)
    #expect(move.position(from: CGPoint(x: -100, y: -200), backingScale: 2) == expected)
}
