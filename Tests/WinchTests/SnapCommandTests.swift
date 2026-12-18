import CoreGraphics
import Foundation
import Testing

@testable import Winch
@testable import WinchCLI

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
    ["snap"], ["snap", "top"], ["snap", "right", "-step", "20"], ["undo", "left"],
    ["snap", "left", "-cycle", "fifths"], ["snap", "fill", "-cycle"],
    ["snap", "topLeft", "-cycle", "thirds"], ["snap", "right", "-cycle", "--cycle"],
    ["snap", "left", "-fill"], ["snap", "center", "-fill"], ["snap", "right", "-fill"],
    ["snap", "topRight", "-fill"], ["snap", "fill", "-fill"], ["snap", "up", "-fill", "-fill"],
    ["snap", "left", "-gap"], ["snap", "left", "-gap", "-5"],
    ["snap", "right", "-gap", "1.5"], ["snap", "right", "-gap", "5", "--gap", "0"],
])
func rejectsInvalidSnapAndUndoArguments(_ arguments: [String]) {
    #expect(WindowCommand(arguments: arguments) == nil)
}

@Test func parsesUndoAndFocusLast() throws {
    let undo = try #require(UndoCommand(arguments: []))
    #expect(WindowCommand(arguments: ["undo"]) == .undo(undo))
    #expect(WindowCommand(arguments: ["focus", "last"]) == .focus(.last))
}

@Test(arguments: [
    (["left", "-cycle"], [400.0, 600.0, 800.0, 900.0, 300.0], false),
    (["right", "-cycle", "all"], [400.0, 600.0, 800.0, 900.0, 300.0], true),
    (["right", "-cycle", "thirds"], [600.0, 800.0, 400.0], true),
    (["left", "--cycle", "fourths"], [600.0, 900.0, 300.0], false),
])
func cyclesThroughWidthsAndWraps(_ arguments: [String], _ widths: [CGFloat], _ fromRight: Bool) throws {
    let command = try #require(SnapCommand(arguments: arguments[...]))
    let bounds = CGRect(x: -1200, y: 30, width: 1200, height: 800)
    var current = CGRect(x: -900, y: 120, width: 600, height: 500)

    for width in widths + widths.prefix(1) {
        let target = try #require(command.frame(in: bounds, from: current))
        let x = fromRight ? bounds.maxX - width : bounds.minX
        #expect(target == CGRect(x: x, y: bounds.minY, width: width, height: bounds.height))
        current = target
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

@Test func recognizesARoundedCycleFrameWithAGap() throws {
    let command = try #require(SnapCommand(arguments: ["right", "--gap", "11", "-cycle"]))
    let bounds = CGRect(x: 0, y: 24, width: 801, height: 600)
    let third = try #require(command.frame(in: bounds))
    #expect(third == CGRect(x: 539.5, y: 24, width: 250.5, height: 589))
    let rounded = CGRect(x: 406, y: 24, width: 384, height: 589)
    #expect(
        command.frame(in: bounds, from: rounded)
            == CGRect(x: 272.5, y: 24, width: 517.5, height: 589))

    let moved = rounded.offsetBy(dx: 40, dy: 0)
    #expect(command.frame(in: bounds, from: moved) == third)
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

@Test func cyclesWindowsWithAppConstrainedFrames() throws {
    let bounds = CGRect(x: 0, y: 39, width: 1800, height: 1130)
    let left = try #require(SnapCommand(arguments: ["left", "-cycle"]))
    let right = try #require(SnapCommand(arguments: ["right", "-cycle"]))
    let leftFrame = CGRect(x: 0, y: 39, width: 1205, height: 1120)
    let rightFrame = CGRect(x: 905, y: 39, width: 885, height: 1120)

    #expect(left.frame(in: bounds, from: leftFrame) == CGRect(x: 0, y: 39, width: 1350, height: 1130))
    #expect(right.frame(in: bounds, from: rightFrame) == CGRect(x: 600, y: 39, width: 1200, height: 1130))
}

@Test func cyclesCenteredWidthsWithAGapAndKeepsTheMidpoint() throws {
    let command = try #require(SnapCommand(arguments: ["center", "-cycle", "thirds", "-gap", "11"]))
    let bounds = CGRect(x: -401, y: 24, width: 801, height: 601)
    var current = CGRect(x: -320, y: 100, width: 400, height: 300)

    for width: CGFloat in [389, 523, 256, 389] {
        let frame = try #require(command.frame(in: bounds, from: current))
        #expect(frame.width == width)
        #expect(frame.midX == bounds.midX)
        #expect(frame.minY == bounds.minY)
        #expect(bounds.maxY - frame.maxY == 11)
        current = frame
    }
}

@Test func advancesPastAClampedStepToAReachableWidth() throws {
    let command = try #require(SnapCommand(arguments: ["left", "-cycle"]))
    let bounds = CGRect(x: 0, y: 0, width: 1800, height: 1000)
    let launch = Date(timeIntervalSince1970: 12345)
    let window = WindowIdentity(pid: 100, id: 1, launchedAt: launch)
    let anotherWindow = WindowIdentity(pid: 100, id: 2, launchedAt: launch)
    let quarter = try #require(
        command.frame(
            in: bounds, from: CGRect(x: 0, y: 0, width: 1350, height: 1000)
        ))
    let clamped = CGRect(x: 0, y: 0, width: 520, height: 1000)
    let progress = SnapCycleProgress(
        window: window, command: command.settings, bounds: bounds, requested: quarter, applied: clamped
    )

    #expect(quarter.width == 450)
    #expect(command.frame(in: bounds, from: clamped, for: window, continuing: progress)?.width == 600)
    #expect(command.frame(in: bounds, from: clamped, for: anotherWindow, continuing: progress)?.width == 600)
    #expect(
        command.frame(
            in: bounds, from: clamped.offsetBy(dx: 30, dy: 0), for: window, continuing: progress
        )?.width == 600)
}

@Test(arguments: ["up", "down"])
func cyclesHeightsFromHalfAndWraps(_ placement: String) throws {
    let bounds = CGRect(x: -801, y: -1224, width: 801, height: 1200)
    let presets: [([String], [CGFloat])] = [
        ([], [600, 800, 900, 300, 400]),
        (["all"], [600, 800, 900, 300, 400]),
        (["thirds"], [600, 800, 400]),
        (["fourths"], [600, 900, 300]),
    ]
    for (preset, heights) in presets {
        let arguments = [placement, "-cycle"] + preset
        let command = try #require(SnapCommand(arguments: arguments[...]))
        let column = CGRect(x: -687.5, y: -912, width: 365.5, height: 515)
        var current = column
        for height in heights + heights.prefix(1) {
            let frame = try #require(command.frame(in: bounds, from: current))
            let y = placement == "up" ? bounds.minY : bounds.maxY - height
            #expect(frame == CGRect(x: column.minX, y: y, width: column.width, height: height))
            current = frame
        }
    }
}

@Test func verticalTilesShareOddGapsAndComplementarySplits() throws {
    let bounds = CGRect(x: -401, y: 24, width: 801, height: 601)
    let up = try #require(SnapCommand(arguments: ["up", "-cycle", "-gap", "11"]))
    let down = try #require(SnapCommand(arguments: ["down", "-gap", "11", "-cycle", "thirds"]))
    let column = CGRect(x: -390, y: 24, width: 779, height: 590)
    let top = try #require(up.frame(in: bounds, from: column))
    let bottom = try #require(down.frame(in: bounds, from: column))
    #expect(top == CGRect(x: -390, y: 24, width: 779, height: 294.5))
    #expect(bottom == CGRect(x: -390, y: 329.5, width: 779, height: 284.5))
    let twoThirds = try #require(up.frame(in: bounds, from: top.integral))
    let lowerTwoThirds = try #require(down.frame(in: bounds, from: bottom.integral))
    let lowerThird = try #require(down.frame(in: bounds, from: lowerTwoThirds))
    #expect(twoThirds.height == 394.5)
    #expect(lowerThird.minY - twoThirds.maxY == 11)
    #expect(down.frame(in: bounds, from: bottom.offsetBy(dx: 0, dy: -40)) == bottom)
    #expect(down.frame(in: CGRect(x: 0, y: 0, width: 800, height: 45)) == nil)
}

@Test(arguments: ["up", "down"])
func verticalCycleRemembersAHeightClampedByTheApp(_ placement: String) throws {
    let command = try #require(SnapCommand(arguments: [placement, "-cycle"]))
    let bounds = CGRect(x: 0, y: 24, width: 800, height: 1200)
    let window = WindowIdentity(pid: 100, id: 1, launchedAt: Date(timeIntervalSince1970: 12345))
    let half = try #require(command.frame(in: bounds))
    let clamped = CGRect(x: 0, y: placement == "up" ? 24 : 524, width: 800, height: 700)
    let progress = SnapCycleProgress(window: window, command: command.settings, bounds: bounds, requested: half, applied: clamped)
    #expect(command.frame(in: bounds, from: clamped, for: window, continuing: progress)?.height == 800)
    #expect(command.frame(in: bounds, from: clamped) == half)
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
    let next = try #require(cycle.frame(in: bounds, from: half))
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
    var current = halfColumn
    for height: CGFloat in [600, 800, 900, 300, 400, 600] {
        let target = try #require(cycle.frame(in: bounds, from: current))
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
