import CoreGraphics
import Testing

@testable import Winch
@testable import WinchCLI

private let directions: [Direction] = [.left, .right, .up, .down]

extension Direction {
    fileprivate var opposite: Self {
        switch self {
        case .left: .right
        case .right: .left
        case .up: .down
        case .down: .up
        }
    }
}

private func rankedIDs(
    in windows: [Window], from focus: Window, toward direction: Direction, displays: [CGRect] = [],
    traversal: WindowHistory.FocusStackTraversal? = nil
) -> [CGWindowID] {
    focusPlan(in: windows, from: focus.frame, toward: direction, focusedWindowID: focus.id, displays: displays, traversal: traversal)
        .candidates.map(\.id)
}

@Test func ordersHorizontalMovementByTheRequestedEdge() {
    let middle = Window(pid: 1, frame: CGRect(x: 0, y: 0, width: 200, height: 100), id: 1)
    let nearLeftEdge = Window(pid: 2, frame: CGRect(x: 10, y: 20, width: 180, height: 100), id: 2)
    let nearRightEdge = Window(pid: 3, frame: CGRect(x: 70, y: -10, width: 125, height: 100), id: 3)
    let leftmost = Window(pid: 4, frame: CGRect(x: -150, y: 0, width: 100, height: 100), id: 4)
    let windows = [nearRightEdge, leftmost, middle, nearLeftEdge]

    let right = rankedIDs(in: windows, from: middle, toward: .right)
    let left = rankedIDs(in: windows, from: middle, toward: .left)

    #expect(right == [2, 3])
    #expect(left == [3, 2, 4])
}

@Test func prefersTheSameColumnBeforeVerticalEdgeOrder() {
    let middle = Window(pid: 1, frame: CGRect(x: 0, y: 0, width: 100, height: 200), id: 1)
    let nearTopEdge = Window(pid: 2, frame: CGRect(x: 400, y: 10, width: 100, height: 180), id: 2)
    let nearBottomEdge = Window(pid: 3, frame: CGRect(x: 10, y: 70, width: 100, height: 125), id: 3)
    let topmost = Window(pid: 4, frame: CGRect(x: 0, y: -150, width: 100, height: 100), id: 4)
    let windows = [nearBottomEdge, topmost, middle, nearTopEdge]

    let down = rankedIDs(in: windows, from: middle, toward: .down)
    let up = rankedIDs(in: windows, from: middle, toward: .up)

    #expect(down == [3, 2])
    #expect(up == [3, 4, 2])
}

// Rotate a leftward layout so every scenario also covers its mirror and both vertical directions.
private func oriented(_ frame: CGRect, toward direction: Direction) -> CGRect {
    switch direction {
    case .left: frame
    case .right: CGRect(x: -frame.maxX, y: frame.minY, width: frame.width, height: frame.height)
    case .up: CGRect(x: frame.minY, y: frame.minX, width: frame.height, height: frame.width)
    case .down: CGRect(x: frame.minY, y: -frame.maxX, width: frame.height, height: frame.width)
    }
}

// Raise each chosen window and carry the same traversal state as successive commands.
private func walk(_ windows: [Window], toward direction: Direction, steps: Int, entered: Bool = false) -> [CGWindowID] {
    var windows = windows
    var traversal: WindowHistory.FocusStackTraversal? =
        entered ? .init(direction: direction, entryID: windows[0].id, focusedID: windows[0].id) : nil
    var result: [CGWindowID] = []
    for _ in 0..<steps {
        let from = windows[0]
        let plan = focusPlan(in: windows, from: from.frame, toward: direction, focusedWindowID: from.id, traversal: traversal)
        guard let next = plan.candidates.first else { break }
        result.append(next.id)
        traversal = plan.traversal(to: next)
        windows = [next] + windows.filter { $0.id != next.id }
    }
    return result
}

@Test(arguments: directions)
func reachesAnOverlappingWindowWithNoDirectRoute(_ direction: Direction) {
    let reverse = direction.opposite
    // Transpose explorer layout 3 so .up restores the original arrangement.
    func window(_ id: CGWindowID, _ x: Int, _ y: Int, _ width: Int, _ height: Int) -> Window {
        let frame = CGRect(x: y, y: x, width: height, height: width)
        return Window(pid: 1, frame: oriented(frame, toward: direction), id: id)
    }
    let windows = [
        window(3, 880, 242, 368, 261), window(5, 1279, 723, 810, 256), window(2, 1045, 795, 471, 253),
        window(1, 181, 683, 560, 404), window(4, 436, 242, 693, 227), window(6, 1205, 548, 566, 624),
    ]
    for source in windows.prefix(3) {
        let order = [source] + windows.filter { $0.id != source.id }
        #expect(walk(order, toward: source.id == 3 ? reverse : direction, steps: 1) == [6])
    }

    // A window on the next display must not change the local choice.
    let screens = [0, 1200].map { oriented(CGRect(x: $0, y: 0, width: 1200, height: 2200), toward: direction) }
    let other = window(7, 100, 1450, 500, 500)
    let plan = focusPlan(in: windows + [other], from: windows[0].frame, toward: reverse, focusedWindowID: 3, displays: screens)
    #expect(plan.candidates.map(\.id) == [6, 2, 1, 5, 7])
}

@Test(arguments: directions)
func entersTheStackThatActuallyReceivedFocus(_ direction: Direction) {
    func tile(_ id: CGWindowID, _ x: Int) -> Window {
        Window(pid: 1, frame: oriented(CGRect(x: -x, y: 0, width: 800, height: 600), toward: direction), id: id)
    }
    let source = tile(1, 0)
    let stack = [tile(4, 1100), tile(3, 1100), tile(2, 1100)]
    let windows = [source, tile(6, 100)] + stack + [tile(5, 2000)]
    let plan = focusPlan(in: windows, from: source.frame, toward: direction, focusedWindowID: 1)
    #expect(plan.candidates.prefix(2).map(\.id) == [6, 4])

    // The first candidate failed. The next press should visit a peer before leaving.
    let target = stack[0]
    let next = focusPlan(
        in: [target] + windows.filter { $0.id != target.id }, from: target.frame, toward: direction,
        focusedWindowID: target.id, traversal: plan.traversal(to: target))
    #expect(next.candidates.first?.id == 2)
}

@Test(arguments: directions)
func finishesAnEnteredStackDespiteOverlappingNeighbours(_ direction: Direction) {
    let reverse = direction.opposite
    func window(_ id: CGWindowID, _ x: Int, _ y: Int, _ width: Int, _ height: Int) -> Window {
        let frame = CGRect(x: x, y: y, width: width, height: height)
        return Window(pid: 1, frame: oriented(frame, toward: direction), id: id)
    }
    let stack = [window(1, 11, 41, 900, 700), window(2, 39, 10, 900, 700), window(3, 65, 43, 900, 700)]
    let right = window(4, 586, 745, 829, 760)
    let left = window(5, -20, 208, 741, 454)
    let above = window(6, 800, -266, 643, 415)
    #expect(walk([right] + stack + [left, above], toward: direction, steps: 2) == [1, 3])
    #expect(walk([left] + stack + [right, above], toward: reverse, steps: 2) == [1, 2])
}

@Test(arguments: directions)
func entersTheVisibleNeighbourBeforeWindowsBehindIt(_ direction: Direction) {
    // Approximate frames in screen points from the four-terminal screenshot.
    func terminal(_ id: CGWindowID, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Window {
        let frame = oriented(CGRect(x: x, y: y, width: w, height: h), toward: direction)
        return Window(pid: 1, frame: frame, id: id)
    }
    let source = terminal(20, 904, 211, 891, 827)
    let beside = terminal(19, 8, 211, 891, 827)
    let middle = terminal(17, 118, 98, 891, 917)
    let back = terminal(22, 282, 17, 688, 541)
    for front in [beside, middle, back] {
        let others = [beside, middle, back].filter { $0.id != front.id }
        let targets = rankedIDs(in: [source, front] + others, from: source, toward: direction)
        #expect(targets == [front.id] + others.map(\.id))
    }
    let towardTitleBars: Direction = direction == .left || direction == .right ? .up : .left
    #expect(walk([beside, source, middle, back], toward: towardTitleBars, steps: 2) == [17, 22])
}

@Test(arguments: directions)
func cyclesOverlappingTilesAtTheEdge(_ direction: Direction) {
    func tile(_ id: CGWindowID, _ distance: CGFloat, _ cross: CGFloat = 0) -> Window {
        let frame = oriented(CGRect(x: -distance, y: cross, width: 800, height: 800), toward: direction)
        return Window(pid: 1, frame: frame, id: id)
    }
    // A neighbouring row must not interrupt a cycle through slightly offset peers.
    let stack = [tile(1, 0), tile(5, 810, 810), tile(4, 810), tile(3, 806), tile(2, 802)]
    #expect(walk(stack, toward: direction, steps: 7) == [4, 2, 3, 4, 2, 3, 4])

    // Two adjacent tiles cover a third window across the seam.
    for (gap, extra, offset): (CGFloat, CGFloat, CGFloat) in [(8, 0, 0), (8, 5, 0), (0, 5, 0), (8, 5, 30)] {
        let middle = CGRect(x: -extra, y: 400 + gap / 2 + offset, width: 800 + 2 * extra, height: 800)
        let tiles = [tile(1, 0), tile(3, 0, 800 + gap), Window(pid: 1, frame: oriented(middle, toward: direction), id: 2)]
        #expect(walk(tiles, toward: direction, steps: 4) == [2, 3, 2, 1])
    }
}

@Test(arguments: directions)
func visitsTheExposedTerminalBeforeItsEnclosingWindow(_ direction: Direction) {
    // Two 688 × 541 terminals staggered by 29 points inside a larger terminal.
    let outer = Window(pid: 1, frame: oriented(CGRect(x: 8, y: 39, width: 891, height: 1126), toward: direction), id: 17)
    let middleFrame = CGRect(x: 37, y: 68, width: 688, height: 541)
    let middle = Window(pid: 1, frame: oriented(middleFrame, toward: direction), id: 19)
    let front = Window(pid: 1, frame: oriented(middleFrame.offsetBy(dx: 29, dy: 29), toward: direction), id: 20)
    #expect(walk([front, middle, outer], toward: direction, steps: 2) == [19, 17])
    // Once cycling, visit each terminal exactly once per lap.
    #expect(walk([outer, middle, front], toward: direction, steps: 4) == [19, 20, 17, 19])

    // A small misalignment should still behave like a single stack.
    let inset = Window(pid: 1, frame: oriented(middleFrame.offsetBy(dx: 8, dy: 8), toward: direction), id: 21)
    #expect(walk([outer, middle, inset], toward: direction, steps: 3) == [19, 21, 17])
}

@Test(arguments: directions)
func revealsCoveredTerminalsOnlyWhenThereIsNoNeighbour(_ direction: Direction) {
    // Mirror the terminals to the trailing side of the enclosing window.
    func terminal(_ id: CGWindowID, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Window {
        let frame = oriented(CGRect(x: -x - w, y: y, width: w, height: h), toward: direction)
        return Window(pid: 1, frame: frame, id: id)
    }
    let outer = terminal(17, 8, 39, 891, 1126)
    let middle = terminal(19, 37, 68, 688, 541)
    let back = terminal(20, 66, 97, 688, 541)
    let neighbour = terminal(23, 533, 39, 891, 1126)
    #expect(walk([outer, middle, back, neighbour], toward: direction, steps: 1) == [23])
    #expect(walk([outer, middle, back], toward: direction, steps: 3) == [19, 20, 17])
    #expect(walk([outer, back, middle], toward: direction, steps: 2) == [20, 19])
}

@Test func cyclesStackedWindowsWhenWindowOrderChanges() {
    let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
    let first = Window(pid: 1, frame: frame, id: 1)
    let second = Window(pid: 2, frame: frame, id: 2)
    let third = Window(pid: 3, frame: frame, id: 3)

    let next = rankedIDs(in: [first, third, second], from: first, toward: .right)
    let afterNext = rankedIDs(in: [second, first, third], from: second, toward: .right)
    let atEnd = rankedIDs(in: [third, second, first], from: third, toward: .right)

    #expect(next == [2, 3])
    #expect(afterNext == [3, 1])
    #expect(atEnd == [1, 2])
}

@Test(arguments: directions, [false, true])
func visitsStaggeredWindowsOneStepAtATime(_ direction: Direction, _ reverseDepth: Bool) {
    let frame = CGRect(x: 100, y: 100, width: 688, height: 541)
    let step: CGFloat = direction == .left || direction == .up ? -29 : 29
    let front = Window(pid: 1, frame: frame, id: 3)
    let middle = Window(pid: 1, frame: frame.offsetBy(dx: step, dy: step), id: 2)
    let back = Window(pid: 1, frame: frame.offsetBy(dx: 2 * step, dy: 2 * step), id: 1)

    let order = reverseDepth ? [front, back, middle] : [front, middle, back]
    #expect(rankedIDs(in: order, from: front, toward: direction) == [middle.id, back.id])
    #expect(rankedIDs(in: [middle, front, back], from: middle, toward: direction).first == back.id)

    // A genuinely separate window still takes priority over cycling a stack.
    let separate = Window(pid: 2, frame: frame.offsetBy(dx: step * 30, dy: step * 30), id: 4)
    #expect(rankedIDs(in: [front, middle, separate], from: front, toward: direction).first == separate.id)
}

@Test(arguments: directions)
func keepsForwardPeersTogetherAcrossTheStackBoundary(_ direction: Direction) {
    let frame = CGRect(x: 100, y: 100, width: 1000, height: 800)
    let sign: CGFloat = direction == .left || direction == .up ? -1 : 1
    let focused = Window(pid: 1, frame: frame, id: 1)
    let others = [20, 41, 61, 80].enumerated().map { index, distance in
        let offset = sign * CGFloat(distance)
        return Window(pid: 1, frame: frame.offsetBy(dx: offset, dy: offset), id: UInt32(index + 2))
    }

    // Only the first two share the focused stack. The next two form their own stack.
    #expect(rankedIDs(in: [focused] + others, from: focused, toward: direction) == [2, 3, 4, 5])
    #expect(rankedIDs(in: [focused] + others.reversed(), from: focused, toward: direction) == [2, 3, 5, 4])
}

@Test func prefersDirectionalWindowsBeforeCyclingTheStack() {
    let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
    let focused = Window(pid: 1, frame: frame, id: 1)
    let stacked = Window(pid: 2, frame: frame.offsetBy(dx: 10, dy: 0), id: 2)
    let behind = Window(pid: 3, frame: frame.offsetBy(dx: -11, dy: 0), id: 3)
    let ahead = Window(pid: 4, frame: frame.offsetBy(dx: 11, dy: 0), id: 4)

    #expect(rankedIDs(in: [stacked, behind, ahead, focused], from: focused, toward: .right) == [4, 2])
}

@Test func wrapsToAnOverlappingWindowAtTheEndOfTheEdgeOrder() {
    let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
    let focused = Window(pid: 1, frame: frame, id: 1)
    let stacked = Window(pid: 2, frame: frame.offsetBy(dx: -10, dy: 0), id: 2)
    let behind = Window(pid: 3, frame: frame.offsetBy(dx: -11, dy: 0), id: 3)

    #expect(rankedIDs(in: [stacked, behind, focused], from: focused, toward: .right) == [2])
}

@Test(arguments: directions, [false, true])
func reachesAnOverlappingWindowThatExtendsPastBothSides(_ direction: Direction, _ largerOverhang: Bool) {
    func orient(_ frame: CGRect) -> CGRect { oriented(frame, toward: direction) }

    let reverse = direction.opposite
    // Approximate the two screenshot layouts in screen points.
    let outer = largerOverhang ? CGRect(x: 0, y: 62, width: 1304, height: 662) : CGRect(x: 0, y: 29, width: 1695, height: 722)
    let inner = largerOverhang ? CGRect(x: 448, y: 0, width: 688, height: 542) : CGRect(x: 603, y: 0, width: 1024, height: 812)
    let wide = Window(pid: 1, frame: orient(outer), id: 1)
    let narrow = Window(pid: 1, frame: orient(inner), id: 2)

    let outward = rankedIDs(in: [narrow, wide], from: narrow, toward: direction)
    let inward = rankedIDs(in: [wide, narrow], from: wide, toward: reverse)

    #expect(outward == [wide.id])
    #expect(inward == [narrow.id])
}

@Test(arguments: [Direction.up, .down, .left, .right])
func reachesACenteredWindowThatExtendsPastTheFocusedEdge(_ direction: Direction) {
    func orient(_ frame: CGRect) -> CGRect {
        switch direction {
        case .up, .down: frame
        case .left, .right: CGRect(x: frame.minY, y: frame.minX, width: frame.height, height: frame.width)
        }
    }

    let wideFrame = orient(CGRect(x: 0, y: 29, width: 1695, height: 722))
    let tallFrame = orient(CGRect(x: 603, y: 0, width: 1024, height: 812))
    let wide = Window(pid: 1, frame: wideFrame, id: 1)
    let tall = Window(pid: 1, frame: tallFrame, id: 2)
    let peer = Window(pid: 2, frame: wideFrame, id: 3)

    let targets = rankedIDs(in: [wide, tall], from: wide, toward: direction)
    let stackTargets = rankedIDs(in: [wide, tall, peer], from: wide, toward: direction)

    #expect(targets == [tall.id])
    #expect(stackTargets == [peer.id, tall.id])
}

@Test func ranksEachOverlapFallbackAfterAllHigherPriorityCandidates() {
    let focused = Window(pid: 1, frame: CGRect(x: 0, y: 0, width: 100, height: 100), id: 1)
    let normal = Window(pid: 2, frame: CGRect(x: -100, y: 0, width: 50, height: 100), id: 2)
    let center = Window(pid: 3, frame: CGRect(x: -50, y: 10, width: 160, height: 90), id: 3)
    let exposed = Window(pid: 4, frame: CGRect(x: -25, y: 10, width: 150, height: 90), id: 4)

    #expect(rankedIDs(in: [focused, exposed, center, normal], from: focused, toward: .left) == [normal.id, center.id, exposed.id])
}

@Test func overlapFallbackRequiresAnExposedEdgeOrDirectionalCenterShiftAndAlignment() {
    let focused = Window(pid: 1, frame: CGRect(x: 0, y: 0, width: 100, height: 100), id: 1)
    let centered = Window(pid: 1, frame: CGRect(x: -11, y: 10, width: 120, height: 90), id: 2)
    let diagonal = Window(pid: 1, frame: CGRect(x: -60, y: 90, width: 170, height: 100), id: 3)
    let oppositeSide = Window(pid: 1, frame: CGRect(x: -30, y: 10, width: 210, height: 90), id: 4)

    #expect(rankedIDs(in: [focused, centered, diagonal, oppositeSide], from: focused, toward: .left).isEmpty)
}

@Test(arguments: [
    (Direction.right, false), (.down, false), (.left, true), (.up, true),
])
func reachesTheEnclosingWindowAfterTheTwoInnerWindows(
    _ direction: Direction,
    _ startsAtLowerRight: Bool
) {
    let outer = Window(pid: 1, frame: CGRect(x: 0, y: 0, width: 1200, height: 800), id: 1)
    let upperLeft = Window(pid: 1, frame: CGRect(x: 180, y: 200, width: 540, height: 420), id: 2)
    let lowerRight = Window(pid: 1, frame: CGRect(x: 460, y: 280, width: 540, height: 420), id: 3)
    let windows = [lowerRight, outer, upperLeft]
    let first = startsAtLowerRight ? lowerRight : upperLeft
    let second = startsAtLowerRight ? upperLeft : lowerRight

    let fromFirst = rankedIDs(in: windows, from: first, toward: direction)
    let fromSecond = rankedIDs(in: windows, from: second, toward: direction)

    #expect(fromFirst == [second.id, outer.id])
    #expect(fromSecond == [outer.id, first.id])
}

@Test func goesToAnEnclosingWindowBeforeWrappingWithinTheStack() {
    let frame = CGRect(x: 100, y: 100, width: 100, height: 100)
    let focused = Window(pid: 1, frame: frame, id: 2)
    let earlier = Window(pid: 1, frame: frame, id: 1)
    let later = Window(pid: 1, frame: frame, id: 3)
    let enclosing = Window(pid: 1, frame: CGRect(x: 0, y: 0, width: 300, height: 300), id: 4)
    let ahead = Window(pid: 1, frame: frame.offsetBy(dx: 120, dy: 0), id: 5)
    let flatRightEdge = Window(pid: 1, frame: CGRect(x: 0, y: 0, width: 200, height: 300), id: 6)
    let partial = Window(pid: 1, frame: CGRect(x: 0, y: 120, width: 400, height: 300), id: 7)
    let farther = Window(pid: 1, frame: CGRect(x: -50, y: 0, width: 400, height: 300), id: 8)

    let ranked = rankedIDs(in: [earlier, focused, later, enclosing, ahead, flatRightEdge, partial, farther], from: focused, toward: .right)

    #expect(ranked == [ahead.id, later.id, enclosing.id, farther.id, earlier.id, partial.id])
}

@Test(arguments: directions, [false, true])
func visitsBothStackedWindowsAndTheSmallerWindow(_ direction: Direction, _ offsetStack: Bool) {
    let firstFrame = CGRect(x: 0, y: 0, width: 1200, height: 800)
    let secondFrame = offsetStack ? CGRect(x: 8, y: 8, width: 1180, height: 780) : firstFrame
    let first = Window(pid: 1, frame: firstFrame, id: 1)
    let second = Window(pid: 1, frame: secondFrame, id: 2)
    let smallFrame =
        switch direction {
        case .left: CGRect(x: 305, y: 220, width: 470, height: 350)
        case .right: CGRect(x: 425, y: 220, width: 470, height: 350)
        case .up: CGRect(x: 365, y: 165, width: 470, height: 350)
        case .down: CGRect(x: 365, y: 285, width: 470, height: 350)
        }
    let small = Window(pid: 1, frame: smallFrame, id: 3)

    #expect(rankedIDs(in: [first, second, small], from: first, toward: direction).first == second.id)
    #expect(rankedIDs(in: [second, first, small], from: second, toward: direction).first == small.id)
    #expect(rankedIDs(in: [small, second, first], from: small, toward: direction).first == second.id)
}

@Test(arguments: directions)
func picksTheFrontmostWindowWhenNoneIsFocused(_ direction: Direction) {
    let rear = Window(pid: 1, frame: CGRect(x: 0, y: 0, width: 100, height: 100), id: 1)
    let front = Window(pid: 2, frame: CGRect(x: 100, y: 0, width: 100, height: 100), id: 2)
    let beyondBoth = CGRect(origin: CGPoint(x: 300, y: 300), size: .zero)

    let targets = focusPlan(in: [front, rear], from: beyondBoth, toward: direction, focusedWindowID: nil)
    #expect(targets.candidates.map(\.id) == [front.id, rear.id])
}

@Test func hasNoCandidatesWhenOnlyTheFocusedWindowIsVisible() {
    let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
    let focused = Window(pid: 1, frame: frame, id: 1)

    #expect(rankedIDs(in: [focused], from: focused, toward: .right).isEmpty)
}

@Test func staysOnTheCurrentDisplayWhenMovingSidewaysAcrossStackedScreens() {
    let lower = CGRect(x: 0, y: 0, width: 1200, height: 800)
    let upper = lower.offsetBy(dx: 0, dy: -800)
    let focused = Window(pid: 1, frame: CGRect(x: 100, y: 80, width: 180, height: 220), id: 1)
    let remote = Window(pid: 1, frame: CGRect(x: 200, y: -200, width: 180, height: 260), id: 2)
    let near = Window(pid: 1, frame: CGRect(x: 400, y: 70, width: 180, height: 100), id: 3)
    let far = Window(pid: 1, frame: CGRect(x: 700, y: 70, width: 180, height: 100), id: 4)

    let ranked = rankedIDs(
        in: [far, remote, focused, near], from: focused, toward: .right, displays: [upper, lower]
    )

    #expect(ranked == [near.id, far.id])
}

@Test func crossesToTheUpperDisplayWhenTheCurrentDisplayHasNoCandidate() {
    let lower = CGRect(x: 0, y: 0, width: 1200, height: 800)
    let upper = lower.offsetBy(dx: 0, dy: -800)
    let focused = Window(pid: 1, frame: CGRect(x: 400, y: 30, width: 200, height: 200), id: 1)
    let below = Window(pid: 1, frame: CGRect(x: 400, y: 300, width: 200, height: 200), id: 2)
    let above = Window(pid: 1, frame: CGRect(x: 400, y: -260, width: 200, height: 200), id: 3)

    let ranked = rankedIDs(
        in: [below, focused, above], from: focused, toward: .up, displays: [upper, lower]
    )

    #expect(ranked == [above.id])
}

@Test(arguments: [Optional<CGWindowID>.none, 99])
func prefersThePointerDisplayWithoutAVisibleFocus(_ focusedID: CGWindowID?) {
    let lower = CGRect(x: 0, y: 0, width: 1200, height: 800)
    let upper = lower.offsetBy(dx: 0, dy: -800)
    let near = Window(pid: 1, frame: CGRect(x: 200, y: 100, width: 200, height: 200), id: 1)
    let far = Window(pid: 1, frame: CGRect(x: 400, y: -450, width: 200, height: 200), id: 2)

    let ranked = focusPlan(
        in: [near, far],
        from: CGRect(origin: CGPoint(x: 100, y: -300), size: .zero),
        toward: .right,
        focusedWindowID: focusedID,
        displays: [lower, upper]
    )

    #expect(ranked.candidates.map(\.id) == [far.id, near.id])
    let emptyDisplay = focusPlan(
        in: [near], from: CGRect(origin: CGPoint(x: 100, y: -300), size: .zero),
        toward: .right, focusedWindowID: focusedID, displays: [lower, upper]
    )
    #expect(emptyDisplay.candidates.map(\.id) == [near.id])
}

@Test func crossesBetweenOffsetStackedDisplaysBeforeLocalFallbacks() {
    let lower = CGRect(x: 0, y: 0, width: 1800, height: 1169)
    let upper = CGRect(x: -419, y: -1440, width: 2560, height: 1440)
    let focused = Window(pid: 1, frame: CGRect(x: 400, y: 30, width: 200, height: 200), id: 2)
    let stacked = Window(pid: 1, frame: focused.frame, id: 1)
    let enclosing = Window(pid: 1, frame: lower, id: 3)
    let above = Window(pid: 1, frame: CGRect(x: 400, y: -260, width: 200, height: 200), id: 4)
    let windows = [stacked, above, focused, enclosing]

    let up = rankedIDs(in: windows, from: focused, toward: .up, displays: [lower, upper])
    let down = rankedIDs(in: windows, from: above, toward: .down, displays: [lower, upper])

    #expect(up == [above.id, enclosing.id, stacked.id])
    #expect(down == [enclosing.id, stacked.id, focused.id])
}

@Test func prefersForwardWindowsBeforeCrossingToTheNextDisplay() {
    let left = CGRect(x: 0, y: 0, width: 1200, height: 800)
    let right = left.offsetBy(dx: 1200, dy: 0)
    let focused = Window(pid: 1, frame: CGRect(x: 100, y: 90, width: 200, height: 200), id: 1)
    let local = Window(pid: 1, frame: CGRect(x: 600, y: 90, width: 200, height: 200), id: 2)
    let remote = Window(pid: 1, frame: CGRect(x: 1210, y: 90, width: 200, height: 200), id: 3)

    let ranked = rankedIDs(in: [remote, local, focused], from: focused, toward: .right, displays: [left, right])

    #expect(ranked == [local.id, remote.id])
}

@Test(arguments: [Direction.left, .right])
func prefersWindowsBesideTheFocusedWindowOnTheUpperDisplay(_ direction: Direction) {
    let upper = CGRect(x: -1000, y: -800, width: 2000, height: 800)
    let lower = upper.offsetBy(dx: 0, dy: 800)

    func window(_ id: CGWindowID, x: CGFloat, y: CGFloat) -> Window {
        let width: CGFloat = 180
        let minX = direction == .right ? x : -x - width
        return Window(pid: 1, frame: CGRect(x: minX, y: y, width: width, height: 200), id: id)
    }

    let focused = window(1, x: 0, y: -650)
    let below = window(2, x: 200, y: -480)
    let beside = window(3, x: 440, y: -630)
    let farther = window(4, x: 690, y: -630)
    let otherDisplay = window(5, x: 190, y: 170)

    let ranked = rankedIDs(
        in: [farther, otherDisplay, below, focused, beside], from: focused, toward: direction, displays: [lower, upper])

    #expect(ranked == [beside.id, farther.id, below.id])
}

@Test(arguments: [false, true])
func entersAnExternalStackAtTheFrontmostWindow(_ offsetStack: Bool) {
    let source = Window(pid: 1, frame: CGRect(x: 0, y: 0, width: 100, height: 100), id: 1)
    let stack = source.frame.offsetBy(dx: 120, dy: 0)
    let rear = Window(pid: 1, frame: stack, id: 2)
    let frontFrame = offsetStack ? stack.offsetBy(dx: 5, dy: 0) : stack
    let front = Window(pid: 1, frame: frontFrame, id: 3)
    let far = Window(pid: 1, frame: stack.offsetBy(dx: 150, dy: 0), id: 4)

    #expect(rankedIDs(in: [source, far, front, rear], from: source, toward: .right) == [front.id, rear.id, far.id])
}

@Test(arguments: directions)
func traversesAnEnteredStackThenExitsOnTheOtherSide(_ direction: Direction) {
    func tile(_ id: CGWindowID, _ x: CGFloat) -> Window {
        Window(pid: 1, frame: oriented(CGRect(x: x, y: 0, width: 800, height: 600), toward: direction), id: id)
    }
    let windows = [tile(1, 810), tile(4, 0), tile(3, 0), tile(2, 0), tile(5, -810)]
    #expect(walk(windows, toward: direction, steps: 4) == [4, 2, 3, 5])
    #expect(walk(Array(windows.dropFirst()), toward: direction, steps: 1) == [5])
}

@Test func visitsTheRestOfTheStackAfterEnteringAtTheLastWindowInStableOrder() {
    let stack = CGRect(x: 0, y: 0, width: 1000, height: 600)
    let rear = Window(pid: 1, frame: stack, id: 1)
    let middle = Window(pid: 1, frame: stack, id: 2)
    let front = Window(pid: 1, frame: stack, id: 3)
    let inner = Window(pid: 1, frame: CGRect(x: 425, y: 100, width: 300, height: 300), id: 4)
    #expect(walk([inner, front, middle, rear], toward: .right, steps: 1) == [front.id])
    // With the nested window behind the peers, finish the stable cycle first.
    #expect(walk([front, middle, rear, inner], toward: .right, steps: 3, entered: true) == [rear.id, middle.id, inner.id])
}

@Test(arguments: directions)
func entersOffsetStackAtTheFrontAcrossTheFocusedEdge(_ direction: Direction) {
    // One peer encloses the source. The other starts five points inside it.
    let inner = Window(pid: 1, frame: oriented(CGRect(x: 0, y: 120, width: 250, height: 200), toward: direction), id: 2)
    let stack = CGRect(x: -645, y: 0, width: 900, height: 600)
    let front = Window(pid: 1, frame: oriented(stack, toward: direction), id: 1)
    let rear = Window(pid: 1, frame: oriented(stack.offsetBy(dx: -10, dy: 0), toward: direction), id: 3)
    #expect(walk([inner, front, rear], toward: direction, steps: 3) == [1, 3, 2])
    #expect(walk([inner, rear, front], toward: direction, steps: 3) == [3, 1, 2])
}

@Test func entersTheFrontOfAnEnclosingStackThatSharesTheFocusedEdge() {
    let inner = Window(pid: 1, frame: CGRect(x: 0, y: 120, width: 250, height: 200), id: 2)
    let stack = CGRect(x: 0, y: 0, width: 900, height: 600)
    let front = Window(pid: 1, frame: stack, id: 1)
    let rear = Window(pid: 1, frame: stack, id: 3)

    #expect(rankedIDs(in: [inner, front, rear], from: inner, toward: .right) == [front.id, rear.id])

    #expect(walk([inner, front, rear], toward: .right, steps: 3) == [front.id, rear.id, inner.id])
}

@Test(arguments: [Direction.up, .down])
func finishesAnEnteredOffsetStackBeforeLeavingForAPartlyExposedWindow(_ direction: Direction) {
    let aligned = CGRect(x: 0, y: 0, width: 900, height: 600)
    let rear = Window(pid: 1, frame: aligned, id: 1)
    let entry = Window(pid: 2, frame: aligned, id: 2)
    let offset = Window(pid: 3, frame: aligned.offsetBy(dx: 10, dy: 0), id: 3)
    let innerY: CGFloat = direction == .up ? 100 : 190
    let inner = Window(pid: 4, frame: CGRect(x: 0, y: innerY, width: 240, height: 310), id: 4)

    #expect(walk([inner, offset, entry, rear], toward: direction, steps: 1) == [entry.id])
    #expect(walk([entry, offset, rear, inner], toward: direction, steps: 3, entered: true) == [offset.id, rear.id, inner.id])
}

@Test(arguments: directions, [false, true])
func revealsTheCoveredWindowBeforeRepeatingAFilledStack(_ direction: Direction, _ inset: Bool) {
    let reverse = direction.opposite
    // Start with the measured leftward layout, then mirror or transpose the frames.
    func orient(_ frame: CGRect) -> CGRect { oriented(frame, toward: direction) }

    let codex = Window(pid: 1, frame: orient(CGRect(x: 2, y: 39, width: 1796, height: 1128)), id: 1)
    let terminal = Window(pid: 2, frame: orient(CGRect(x: 2, y: 39, width: 1794, height: 1127)), id: 2)
    let browserFrame = CGRect(x: 605, y: inset ? 34 : 39, width: inset ? 1140 : 1185, height: 1120)
    let browser = Window(pid: 3, frame: orient(browserFrame), id: 3)

    let entering = rankedIDs(in: [browser, codex, terminal], from: browser, toward: direction)
    let fromCodex = rankedIDs(
        in: [codex, browser, terminal], from: codex, toward: direction,
        traversal: .init(direction: direction, entryID: codex.id, focusedID: codex.id))
    let fromTerminal = rankedIDs(
        in: [terminal, codex, browser], from: terminal, toward: direction,
        traversal: .init(direction: direction, entryID: codex.id, focusedID: terminal.id))
    let backToBrowser = rankedIDs(in: [terminal, codex, browser], from: terminal, toward: reverse)

    #expect(entering.first == codex.id)
    #expect(fromCodex == [terminal.id, browser.id])
    #expect(fromTerminal == [browser.id, codex.id])
    #expect(backToBrowser.first == browser.id)
}

@Test func largerOverhangLeavesAWindowAsAnIndependentTarget() {
    let front = Window(pid: 1, frame: CGRect(x: 0, y: 40, width: 1800, height: 1120), id: 1)
    let rear = Window(pid: 2, frame: front.frame, id: 2)
    let browser = Window(pid: 3, frame: CGRect(x: 600, y: 20, width: 1193, height: 1120), id: 3)
    let targets = rankedIDs(
        in: [front, browser, rear], from: front, toward: .left, traversal: .init(direction: .left, entryID: front.id, focusedID: front.id))

    #expect(targets.first == browser.id)
}

@Test(arguments: [Direction.right, .left, .down, .up], [false, true])
func ranksNestedWindowsByDirectionalAdvanceThenDepth(_ direction: Direction, _ materiallyAhead: Bool) {
    func orient(_ frame: CGRect) -> CGRect { oriented(frame, toward: direction.opposite) }

    let front = Window(pid: 1, frame: orient(CGRect(x: 0, y: 47, width: 1796, height: 1128)), id: 1)
    let browserFrame = CGRect(x: materiallyAhead ? 604 : 340, y: 39, width: 1188, height: 1122)
    let browser = Window(pid: 2, frame: orient(browserFrame), id: 2)
    let rear = Window(pid: 3, frame: orient(CGRect(x: 0, y: 39, width: 1794, height: 1127)), id: 3)
    let fromFront = focusPlan(
        in: [front, browser, rear], from: front.frame, toward: direction,
        focusedWindowID: front.id)
    #expect(fromFront.candidates.map(\.id) == [browser.id, rear.id])
    let fromFrontWithRearAboveBrowser = rankedIDs(in: [front, rear, browser], from: front, toward: direction)
    let expected = materiallyAhead ? [browser.id, rear.id] : [rear.id, browser.id]
    #expect(fromFrontWithRearAboveBrowser == expected)

    let resume = focusPlan(
        in: [browser, front, rear], from: browser.frame, toward: direction,
        focusedWindowID: browser.id, traversal: fromFront.traversal(to: browser))
    #expect(resume.candidates.first?.id == rear.id)

    let resumed = resume.traversal(to: rear)
    let wrap = focusPlan(
        in: [rear, browser, front], from: rear.frame, toward: direction,
        focusedWindowID: rear.id, traversal: resumed)
    #expect(wrap.candidates.map(\.id) == [front.id, browser.id])

    // Moving out of the stack or losing its entry must restore normal priority.
    let moved = Window(pid: browser.pid, frame: orient(CGRect(x: 1800, y: 40, width: 800, height: 900)), id: browser.id)
    for windows in [[rear, moved, front], [rear, moved], [rear, browser]] {
        let next = focusPlan(in: windows, from: rear.frame, toward: direction, focusedWindowID: rear.id, traversal: resumed)
        #expect(next.candidates.first?.id == browser.id)
    }
}

@Test(arguments: directions)
func reachesCoveredWindowAfterCyclingPeers(_ direction: Direction) {
    let frame = oriented(CGRect(x: 0, y: 0, width: 1000, height: 600), toward: direction)
    let front = Window(pid: 1, frame: frame, id: 1)
    let rear = Window(pid: 1, frame: frame, id: 2)
    let inner = Window(pid: 1, frame: oriented(CGRect(x: 600, y: 0, width: 300, height: 600), toward: direction), id: 3)
    #expect(walk([front, inner, rear], toward: direction, steps: 6) == [2, 3, 1, 2, 3, 1])
    let ahead = Window(pid: 1, frame: oriented(CGRect(x: 100, y: 0, width: 300, height: 600), toward: direction), id: 3)
    #expect(walk([front, ahead, rear], toward: direction, steps: 6) == [3, 2, 1, 3, 2, 1])

    // Both inner peers get a turn, then we resume the outer cycle.
    let sibling = Window(pid: 1, frame: ahead.frame, id: 4)
    #expect(walk([front, ahead, sibling, rear], toward: direction, steps: 8) == [3, 4, 2, 1, 3, 4, 2, 1])
}

@Test(arguments: directions)
func cyclesStaggeredTerminalsInsideAnOuterWindow(_ direction: Direction) {
    func terminal(_ id: CGWindowID, _ frame: CGRect) -> Window {
        Window(pid: 1, frame: oriented(frame, toward: direction), id: id)
    }
    let outer = terminal(17, CGRect(x: 8, y: 39, width: 891, height: 1126))
    let small = CGRect(x: 37, y: 68, width: 688, height: 541)
    let stack = [terminal(19, small), terminal(20, small.offsetBy(dx: 29, dy: 29)), terminal(21, small.offsetBy(dx: 58, dy: 58)), outer]
    let neighbour = terminal(0, CGRect(x: 533, y: 39, width: 688, height: 541))
    let sequence = walk([neighbour] + stack, toward: direction, steps: 12)
    #expect(sequence == [19, 20, 21, 17, 19, 20, 21, 17, 19, 20, 21, 17])

    let inward = focusPlan(in: stack, from: outer.frame, toward: direction, focusedWindowID: outer.id)
    let target = inward.candidates[0]
    let outward = direction.opposite
    let exit = focusPlan(
        in: [target, neighbour] + stack.filter { $0.id != target.id }, from: target.frame,
        toward: outward, focusedWindowID: target.id, traversal: inward.traversal(to: target))
    #expect(exit.candidates.first?.id == neighbour.id)

    // Continue through the stagger before leaving for the overlapping neighbour.
    #expect(walk(stack + [neighbour], toward: outward, steps: 3) == [20, 21, 0])
    #expect(walk([stack[0], stack[1], neighbour, stack[2], outer], toward: outward, steps: 3) == [20, 21, 0])
}

@Test(arguments: directions)
func prefersTheNextStackPeerOverADiagonalWindow(_ direction: Direction) {
    // Transpose the screenshot so the up case restores the original frames.
    func terminal(_ id: CGWindowID, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat = 688, _ height: CGFloat = 541) -> Window {
        Window(pid: 1, frame: oriented(CGRect(x: y, y: x, width: height, height: width), toward: direction), id: id)
    }
    let windows = [
        terminal(20, 66, 97), terminal(19, 37, 68), terminal(21, 95, 126),
        terminal(17, 8, 39, 891, 1126), terminal(0, 533, 39),
    ]
    #expect(walk(windows, toward: direction, steps: 8) == [19, 17, 21, 20, 19, 17, 21, 20])
    let sideways: Direction = direction == .up || direction == .down ? .right : .down
    #expect(walk(windows, toward: sideways, steps: 2) == [21, 0])
}

@Test(arguments: directions)
func followsOverlappingWindowsOfDifferentSizes(_ direction: Direction) {
    func window(_ id: CGWindowID, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> Window {
        Window(pid: 1, frame: oriented(CGRect(x: x, y: y, width: width, height: height), toward: direction), id: id)
    }
    let first = window(1, 260, 100, 550, 500)
    let second = window(2, 180, 170, 600, 410)
    let third = window(3, 80, 90, 620, 480)
    let outer = window(4, 0, 0, 900, 800)
    let outside = window(5, -430, 120, 760, 500)
    let farther = window(6, -1050, 100, 670, 500)
    #expect(walk([first, third, second, outer, outside], toward: direction, steps: 3) == [2, 3, 5])
    #expect(walk([first, third, second, outside, farther], toward: direction, steps: 4) == [2, 3, 5, 6])
    #expect(walk([first, second, outside, third, outer], toward: direction, steps: 3) == [2, 3, 5])
    #expect(walk([first, outside, second, third, outer], toward: direction, steps: 1) == [5])
}
