import CoreGraphics
import Testing
@testable import Winch

@Test(arguments: [
    (SnapCommand.left, CGRect(x: -401, y: 24, width: 400, height: 601)),
    (.right, CGRect(x: -1, y: 24, width: 401, height: 601)),
    (.topLeft, CGRect(x: -401, y: 24, width: 400, height: 300)),
    (.topRight, CGRect(x: -1, y: 24, width: 401, height: 300)),
    (.bottomLeft, CGRect(x: -401, y: 324, width: 400, height: 301)),
    (.bottomRight, CGRect(x: -1, y: 324, width: 401, height: 301)),
    (.fill, CGRect(x: -401, y: 24, width: 801, height: 601)),
])
func snapsToTheRequestedRegion(_ command: SnapCommand, _ expected: CGRect) {
    let bounds = CGRect(x: -401, y: 24, width: 801, height: 601)
    #expect(WindowCommand(arguments: ["snap", command.rawValue]) == .snap(command))
    #expect(command.frame(in: bounds) == expected)
}

@Test(arguments: [["snap"], ["snap", "top"], ["snap", "right", "-step", "20"], ["undo", "left"]])
func rejectsInvalidSnapAndUndoArguments(_ arguments: [String]) {
    #expect(WindowCommand(arguments: arguments) == nil)
}

@Test func parsesUndoAndFocusLast() throws {
    let undo = try #require(UndoCommand(arguments: []))
    #expect(WindowCommand(arguments: ["undo"]) == .undo(undo))
    #expect(WindowCommand(arguments: ["focus", "last"]) == .focus(.last))
}
