import CoreGraphics
import Testing
@testable import WindowFocus

@Test func parsesFocusAndResizeCommands() throws {
    #expect(WindowCommand(arguments: ["right"]) == .focus(.right))

    let increase = try #require(WindowResize(arguments: ["increase", "horizontal"]))
    #expect(increase.step == 10)
    #expect(increase.axis == .horizontal)
    #expect(increase.operation == .increase)

    let decrease = try #require(WindowResize(arguments: ["decrease", "vertical", "-step", "20"]))
    #expect(decrease.step == 20)
    #expect(decrease.axis == .vertical)
    #expect(decrease.operation == .decrease)
    #expect(WindowCommand(arguments: ["decrease", "vertical", "--step", "20"]) == .resize(decrease))
}

@Test(arguments: [
    ["increase"],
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
    let resize = try #require(WindowResize(arguments: ["increase", "horizontal", "-step", "10"]))
    let frame = CGRect(x: 100, y: 200, width: 400, height: 300)
    let size = try #require(resize.targetSize(from: frame.size, backingScale: 1))

    #expect(resize.positionedFrame(from: frame, applying: size)
        == CGRect(x: 95, y: 200, width: 410, height: 300))
}

@Test func shrinksVerticallyAroundTheCenterAtRetinaScale() throws {
    let resize = try #require(WindowResize(arguments: ["decrease", "vertical", "-step", "20"]))
    let frame = CGRect(x: -200, y: -300, width: 400, height: 300)
    let size = try #require(resize.targetSize(from: frame.size, backingScale: 2))

    #expect(resize.positionedFrame(from: frame, applying: size)
        == CGRect(x: -200, y: -295, width: 400, height: 290))
}

@Test func centersTheActualSizeWhenTheAppRoundsIt() throws {
    let resize = try #require(WindowResize(arguments: ["increase", "horizontal"]))
    let frame = CGRect(x: 100, y: 200, width: 400, height: 300)

    #expect(resize.positionedFrame(from: frame, applying: CGSize(width: 407, height: 300))
        == CGRect(x: 96.5, y: 200, width: 407, height: 300))
    #expect(resize.positionedFrame(from: frame, applying: CGSize(width: 407, height: 301)) == nil)
    #expect(resize.positionedFrame(from: frame, applying: frame.size) == nil)
}

@Test func rejectsAResizeThatWouldRemoveTheWindowHeight() throws {
    let resize = try #require(WindowResize(arguments: ["decrease", "vertical", "-step", "20"]))

    #expect(resize.targetSize(from: CGSize(width: 400, height: 20), backingScale: 1) == nil)
}

@Test(arguments: [
    (305.0, 300.0), (595.0, 575.0),
])
func shiftsVerticalGrowthToTheFreeEdge(_ originalY: CGFloat, _ expectedY: CGFloat) throws {
    let resize = try #require(WindowResize(arguments: ["increase", "vertical", "-step", "50"]))
    let bounds = CGRect(x: 0, y: 300, width: 900, height: 600)
    let frame = CGRect(x: 100, y: originalY, width: 400, height: 300)
    let size = try #require(resize.targetSize(from: frame.size, backingScale: 2, within: bounds))

    #expect(resize.positionedFrame(from: frame, applying: size, within: bounds)
        == CGRect(x: 100, y: expectedY, width: 400, height: 325))
}

@Test(arguments: [
    (-395.0, -400.0), (195.0, 150.0),
])
func shiftsHorizontalGrowthToTheFreeEdge(_ originalX: CGFloat, _ expectedX: CGFloat) throws {
    let resize = try #require(WindowResize(arguments: ["increase", "horizontal", "-step", "50"]))
    let bounds = CGRect(x: -400, y: 0, width: 1000, height: 700)
    let frame = CGRect(x: originalX, y: 100, width: 400, height: 300)
    let size = try #require(resize.targetSize(from: frame.size, backingScale: 1, within: bounds))

    #expect(resize.positionedFrame(from: frame, applying: size, within: bounds)
        == CGRect(x: expectedX, y: 100, width: 450, height: 300))
}

@Test func growsAsFarAsPossibleWhenNeitherEdgeCanFitTheFullStep() throws {
    let resize = try #require(WindowResize(arguments: ["increase", "vertical", "-step", "50"]))
    let bounds = CGRect(x: 0, y: 24, width: 900, height: 620)
    let frame = CGRect(x: 100, y: 28, width: 400, height: 600)
    let size = try #require(resize.targetSize(from: frame.size, backingScale: 1, within: bounds))

    let grown = try #require(resize.positionedFrame(from: frame, applying: size, within: bounds))
    #expect(grown == CGRect(x: 100, y: 24, width: 400, height: 620))
    #expect(resize.positionedFrame(from: grown, applying: grown.size, within: bounds) == nil)
}

@Test func horizontalDecreaseMovesEachEdgeByHalfTheStep() throws {
    let resize = try #require(WindowResize(arguments: ["decrease", "horizontal", "-step", "20"]))
    let frame = CGRect(x: 100, y: 200, width: 400, height: 300)
    let target = try #require(resize.targetSize(from: frame.size, backingScale: 1))
    let result = try #require(resize.positionedFrame(from: frame, applying: target))

    #expect(result.minX == frame.minX + 10)
    #expect(result.maxX == frame.maxX - 10)
    #expect(result.minY == frame.minY)
    #expect(result.maxY == frame.maxY)
}
