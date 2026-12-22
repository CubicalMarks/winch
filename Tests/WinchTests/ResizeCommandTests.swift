import CoreGraphics
import Testing

@testable import Winch
@testable import WinchCLI

@Test func parsesResizeCommands() throws {
    let grow = try #require(ResizeCommand(arguments: ["grow", "horizontal"]))
    #expect(WindowCommand(arguments: ["increase", "horizontal"]) == .resize(grow))
    #expect(CommandHelp.usageError("increase") == CommandHelp.usageError("grow"))
    #expect(grow.step == 10)
    #expect(grow.anchor == nil)
    #expect(grow.axis == .horizontal)
    #expect(grow.operation == .grow)

    let shrink = try #require(ResizeCommand(arguments: ["shrink", "vertical", "-step", "20"]))
    #expect(shrink.step == 20)
    #expect(shrink.axis == .vertical)
    #expect(shrink.operation == .shrink)
    #expect(WindowCommand(arguments: ["decrease", "vertical", "--step", "20"]) == .resize(shrink))
}

@Test(arguments: [
    ["grow"],
    ["grow", "horizontal", "-anchor"],
    ["grow", "horizontal", "-anchor", "middle"],
    ["grow", "horizontal", "-anchor", "left", "--anchor", "right"],
    ["grow", "horizontal", "-step", "20", "--step", "30"],
    ["grow", "diagonal"],
    ["grow", "horizontal", "-step"],
    ["grow", "horizontal", "-step", "0"],
    ["grow", "horizontal", "-step", "-10"],
    ["shrink", "vertical", "-step", "1.5"],
    ["shrink", "vertical", "-other", "20"],
    ["shrink", "vertical", "-step", "20", "extra"],
])
func rejectsInvalidResizeArguments(_ arguments: [String]) {
    #expect(WindowCommand(arguments: arguments) == nil)
}

@Test func growsHorizontallyAroundTheCenter() throws {
    let resize = try #require(ResizeCommand(arguments: ["grow", "horizontal", "-step", "10"]))
    let frame = CGRect(x: 100, y: 200, width: 400, height: 300)
    let size = try #require(resize.targetSize(from: frame))

    #expect(
        resize.positionedFrame(from: frame, applying: size)
            == CGRect(x: 95, y: 200, width: 410, height: 300))
}

@Test func shrinksVerticallyAroundTheCenter() throws {
    let resize = try #require(ResizeCommand(arguments: ["shrink", "vertical", "-step", "20"]))
    let frame = CGRect(x: -200, y: -300, width: 400, height: 300)
    let size = try #require(resize.targetSize(from: frame))

    #expect(
        resize.positionedFrame(from: frame, applying: size)
            == CGRect(x: -200, y: -290, width: 400, height: 280))
}

@Test func centersTheActualSizeWhenTheAppRoundsIt() throws {
    let resize = try #require(ResizeCommand(arguments: ["grow", "horizontal"]))
    let frame = CGRect(x: 100, y: 200, width: 400, height: 300)

    #expect(
        resize.positionedFrame(from: frame, applying: CGSize(width: 407, height: 300))
            == CGRect(x: 96.5, y: 200, width: 407, height: 300))
    #expect(resize.positionedFrame(from: frame, applying: CGSize(width: 407, height: 301)) == nil)
    #expect(resize.positionedFrame(from: frame, applying: frame.size) == nil)
}

@Test func rejectsAResizeThatWouldRemoveTheWindowHeight() throws {
    let resize = try #require(ResizeCommand(arguments: ["shrink", "vertical", "-step", "20"]))

    #expect(resize.targetSize(from: CGRect(x: 0, y: 0, width: 400, height: 20)) == nil)
}

@Test(arguments: [
    (305.0, 300.0), (595.0, 550.0),
])
func shiftsVerticalGrowthToTheFreeEdge(_ originalY: CGFloat, _ expectedY: CGFloat) throws {
    let resize = try #require(ResizeCommand(arguments: ["grow", "vertical", "-step", "50"]))
    let bounds = CGRect(x: 0, y: 300, width: 900, height: 600)
    let frame = CGRect(x: 100, y: originalY, width: 400, height: 300)
    let size = try #require(resize.targetSize(from: frame, within: bounds))

    #expect(
        resize.positionedFrame(from: frame, applying: size, within: bounds)
            == CGRect(x: 100, y: expectedY, width: 400, height: 350))
}

@Test(arguments: [
    (-395.0, -400.0), (195.0, 150.0),
])
func shiftsHorizontalGrowthToTheFreeEdge(_ originalX: CGFloat, _ expectedX: CGFloat) throws {
    let resize = try #require(ResizeCommand(arguments: ["grow", "horizontal", "-step", "50"]))
    let bounds = CGRect(x: -400, y: 0, width: 1000, height: 700)
    let frame = CGRect(x: originalX, y: 100, width: 400, height: 300)
    let size = try #require(resize.targetSize(from: frame, within: bounds))

    #expect(
        resize.positionedFrame(from: frame, applying: size, within: bounds)
            == CGRect(x: expectedX, y: 100, width: 450, height: 300))
}

@Test func growsAsFarAsPossibleWhenNeitherEdgeCanFitTheFullStep() throws {
    let resize = try #require(ResizeCommand(arguments: ["grow", "vertical", "-step", "50"]))
    let bounds = CGRect(x: 0, y: 24, width: 900, height: 620)
    let frame = CGRect(x: 100, y: 28, width: 400, height: 600)
    let size = try #require(resize.targetSize(from: frame, within: bounds))

    let grown = try #require(resize.positionedFrame(from: frame, applying: size, within: bounds))
    #expect(grown == CGRect(x: 100, y: 24, width: 400, height: 620))
    #expect(resize.positionedFrame(from: grown, applying: grown.size, within: bounds) == nil)
}

@Test func horizontalDecreaseMovesEachEdgeByHalfTheStep() throws {
    let resize = try #require(ResizeCommand(arguments: ["shrink", "horizontal", "-step", "20"]))
    let frame = CGRect(x: 100, y: 200, width: 400, height: 300)
    let target = try #require(resize.targetSize(from: frame))
    let result = try #require(resize.positionedFrame(from: frame, applying: target))

    #expect(result.minX == frame.minX + 10)
    #expect(result.maxX == frame.maxX - 10)
    #expect(result.minY == frame.minY)
    #expect(result.maxY == frame.maxY)
}

@Test(arguments: [
    (ResizeCommand.Anchor.topLeft, 100.0, 200.0),
    (.top, 90.0, 200.0),
    (.topRight, 80.0, 200.0),
    (.left, 100.0, 210.0),
    (.center, 90.0, 210.0),
    (.right, 80.0, 210.0),
    (.bottomLeft, 100.0, 220.0),
    (.bottom, 90.0, 220.0),
    (.bottomRight, 80.0, 220.0),
])
func keepsTheRequestedAnchorFixed(_ anchor: ResizeCommand.Anchor, _ x: CGFloat, _ y: CGFloat) throws {
    let horizontal = try #require(
        ResizeCommand(
            arguments: ["grow", "horizontal", "-anchor", anchor.rawValue, "-step", "20"]
        ))
    let vertical = try #require(
        ResizeCommand(
            arguments: ["shrink", "vertical", "--step", "20", "--anchor", anchor.rawValue]
        ))
    let frame = CGRect(x: 100, y: 200, width: 400, height: 300)
    let grown = try #require(horizontal.targetSize(from: frame))
    let shrunk = try #require(vertical.targetSize(from: frame))

    #expect(
        horizontal.positionedFrame(from: frame, applying: grown)
            == CGRect(x: x, y: 200, width: 420, height: 300))
    #expect(
        vertical.positionedFrame(from: frame, applying: shrunk)
            == CGRect(x: 100, y: y, width: 400, height: 280))
}

@Test(arguments: [
    ("horizontal", "left", 90), ("horizontal", "right", 10),
    ("vertical", "top", 90), ("vertical", "bottom", 10),
    ("horizontal", "center", 90), ("vertical", "center", 10),
])
func anchoredGrowthContinuesOnTheOppositeSide(axis: String, anchor: String, offset: Int) throws {
    let resize = try #require(ResizeCommand(arguments: ["grow", axis, "-anchor", anchor, "-step", "48"]))
    let bounds = CGRect(x: -500, y: 40, width: 500, height: 500)
    func frame(_ start: Int, _ length: Int) -> CGRect {
        if axis == "horizontal" {
            return CGRect(x: -500 + start, y: 100, width: length, height: 300)
        }
        return CGRect(x: -450, y: 40 + start, width: 300, height: length)
    }

    var current = frame(offset, 400)
    for length in [448, 496, 500] {
        let size = try #require(resize.targetSize(from: current, within: bounds))
        current = try #require(resize.positionedFrame(from: current, applying: size, within: bounds))
        #expect(current == frame(offset == 90 ? 500 - length : 0, length))
    }
}

@Test func anchorsTheSizeActuallyAppliedByTheApp() throws {
    let resize = try #require(ResizeCommand(arguments: ["shrink", "vertical", "-anchor", "bottom"]))
    let frame = CGRect(x: 100, y: 200, width: 400, height: 300)

    #expect(
        resize.positionedFrame(from: frame, applying: CGSize(width: 400, height: 294))
            == CGRect(x: 100, y: 206, width: 400, height: 294))
}
