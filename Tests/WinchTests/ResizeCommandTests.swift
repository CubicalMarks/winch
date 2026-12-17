import CoreGraphics
import Testing

@testable import Winch
@testable import WinchCLI

@Test func parsesResizeCommands() throws {
    let increase = try #require(ResizeCommand(arguments: ["increase", "horizontal"]))
    #expect(increase.step == 10)
    #expect(increase.anchor == nil)
    #expect(increase.axis == .horizontal)
    #expect(increase.operation == .increase)

    let decrease = try #require(ResizeCommand(arguments: ["decrease", "vertical", "-step", "20"]))
    #expect(decrease.step == 20)
    #expect(decrease.axis == .vertical)
    #expect(decrease.operation == .decrease)
    #expect(WindowCommand(arguments: ["decrease", "vertical", "--step", "20"]) == .resize(decrease))
}

@Test(arguments: [
    ["increase"],
    ["increase", "horizontal", "-anchor"],
    ["increase", "horizontal", "-anchor", "middle"],
    ["increase", "horizontal", "-anchor", "left", "--anchor", "right"],
    ["increase", "horizontal", "-step", "20", "--step", "30"],
    ["increase", "diagonal"],
    ["increase", "horizontal", "-step"],
    ["increase", "horizontal", "-step", "0"],
    ["increase", "horizontal", "-step", "-10"],
    ["decrease", "vertical", "-step", "1.5"],
    ["decrease", "vertical", "-other", "20"],
    ["decrease", "vertical", "-step", "20", "extra"],
])
func rejectsInvalidResizeArguments(_ arguments: [String]) {
    #expect(WindowCommand(arguments: arguments) == nil)
}

@Test func growsHorizontallyAroundTheCenter() throws {
    let resize = try #require(ResizeCommand(arguments: ["increase", "horizontal", "-step", "10"]))
    let frame = CGRect(x: 100, y: 200, width: 400, height: 300)
    let size = try #require(resize.targetSize(from: frame))

    #expect(
        resize.positionedFrame(from: frame, applying: size)
            == CGRect(x: 95, y: 200, width: 410, height: 300))
}

@Test func shrinksVerticallyAroundTheCenter() throws {
    let resize = try #require(ResizeCommand(arguments: ["decrease", "vertical", "-step", "20"]))
    let frame = CGRect(x: -200, y: -300, width: 400, height: 300)
    let size = try #require(resize.targetSize(from: frame))

    #expect(
        resize.positionedFrame(from: frame, applying: size)
            == CGRect(x: -200, y: -290, width: 400, height: 280))
}

@Test func centersTheActualSizeWhenTheAppRoundsIt() throws {
    let resize = try #require(ResizeCommand(arguments: ["increase", "horizontal"]))
    let frame = CGRect(x: 100, y: 200, width: 400, height: 300)

    #expect(
        resize.positionedFrame(from: frame, applying: CGSize(width: 407, height: 300))
            == CGRect(x: 96.5, y: 200, width: 407, height: 300))
    #expect(resize.positionedFrame(from: frame, applying: CGSize(width: 407, height: 301)) == nil)
    #expect(resize.positionedFrame(from: frame, applying: frame.size) == nil)
}

@Test func rejectsAResizeThatWouldRemoveTheWindowHeight() throws {
    let resize = try #require(ResizeCommand(arguments: ["decrease", "vertical", "-step", "20"]))

    #expect(resize.targetSize(from: CGRect(x: 0, y: 0, width: 400, height: 20)) == nil)
}

@Test(arguments: [
    (305.0, 300.0), (595.0, 550.0),
])
func shiftsVerticalGrowthToTheFreeEdge(_ originalY: CGFloat, _ expectedY: CGFloat) throws {
    let resize = try #require(ResizeCommand(arguments: ["increase", "vertical", "-step", "50"]))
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
    let resize = try #require(ResizeCommand(arguments: ["increase", "horizontal", "-step", "50"]))
    let bounds = CGRect(x: -400, y: 0, width: 1000, height: 700)
    let frame = CGRect(x: originalX, y: 100, width: 400, height: 300)
    let size = try #require(resize.targetSize(from: frame, within: bounds))

    #expect(
        resize.positionedFrame(from: frame, applying: size, within: bounds)
            == CGRect(x: expectedX, y: 100, width: 450, height: 300))
}

@Test func growsAsFarAsPossibleWhenNeitherEdgeCanFitTheFullStep() throws {
    let resize = try #require(ResizeCommand(arguments: ["increase", "vertical", "-step", "50"]))
    let bounds = CGRect(x: 0, y: 24, width: 900, height: 620)
    let frame = CGRect(x: 100, y: 28, width: 400, height: 600)
    let size = try #require(resize.targetSize(from: frame, within: bounds))

    let grown = try #require(resize.positionedFrame(from: frame, applying: size, within: bounds))
    #expect(grown == CGRect(x: 100, y: 24, width: 400, height: 620))
    #expect(resize.positionedFrame(from: grown, applying: grown.size, within: bounds) == nil)
}

@Test func horizontalDecreaseMovesEachEdgeByHalfTheStep() throws {
    let resize = try #require(ResizeCommand(arguments: ["decrease", "horizontal", "-step", "20"]))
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
            arguments: ["increase", "horizontal", "-anchor", anchor.rawValue, "-step", "20"]
        ))
    let vertical = try #require(
        ResizeCommand(
            arguments: ["decrease", "vertical", "--step", "20", "--anchor", anchor.rawValue]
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

@Test func anchoredGrowthStopsAtTheDisplayEdge() throws {
    let right = try #require(ResizeCommand(arguments: ["increase", "horizontal", "-anchor", "right"]))
    let center = try #require(ResizeCommand(arguments: ["increase", "horizontal", "-anchor", "center"]))
    let left = try #require(ResizeCommand(arguments: ["increase", "horizontal", "-anchor", "left"]))
    let bounds = CGRect(x: -500, y: 0, width: 405, height: 700)
    let frame = CGRect(x: -498, y: 100, width: 400, height: 300)
    let rightSize = try #require(right.targetSize(from: frame, within: bounds))
    let centerSize = try #require(center.targetSize(from: frame, within: bounds))
    let leftSize = try #require(left.targetSize(from: frame, within: bounds))

    let grown = try #require(right.positionedFrame(from: frame, applying: rightSize, within: bounds))
    #expect(grown == CGRect(x: -500, y: 100, width: 402, height: 300))
    #expect(right.positionedFrame(from: grown, applying: grown.size, within: bounds) == nil)
    #expect(
        center.positionedFrame(from: frame, applying: centerSize, within: bounds)
            == CGRect(x: -500, y: 100, width: 404, height: 300))
    #expect(
        left.positionedFrame(from: frame, applying: leftSize, within: bounds)
            == CGRect(x: -498, y: 100, width: 403, height: 300))
}

@Test func anchorsTheSizeActuallyAppliedByTheApp() throws {
    let resize = try #require(ResizeCommand(arguments: ["decrease", "vertical", "-anchor", "bottom"]))
    let frame = CGRect(x: 100, y: 200, width: 400, height: 300)

    #expect(
        resize.positionedFrame(from: frame, applying: CGSize(width: 400, height: 294))
            == CGRect(x: 100, y: 206, width: 400, height: 294))
}
