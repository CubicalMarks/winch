import Testing

@testable import Winch
@testable import WinchCLI

@Test(arguments: [Direction.left, .right, .up, .down])
func parsesFocusWithADirection(_ direction: Direction) {
    #expect(WindowCommand(arguments: ["focus", direction.rawValue]) == .focus(.direction(direction)))
    #expect(WindowCommand(arguments: [direction.rawValue]) == nil)
}

@Test(arguments: [["focus"], ["focus", "diagonal"], ["focus", "left", "-step", "10"]])
func rejectsInvalidFocusArguments(_ arguments: [String]) {
    #expect(WindowCommand(arguments: arguments) == nil)
}
