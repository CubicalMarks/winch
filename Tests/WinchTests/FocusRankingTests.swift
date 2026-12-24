import CoreGraphics
import Testing

@testable import Winch
@testable import WinchCLI

@Test func ordersHorizontalMovementByTheRequestedEdge() {
    let middle = Window(pid: 1, frame: CGRect(x: 0, y: 0, width: 200, height: 100), id: 1)
    let nearLeftEdge = Window(pid: 2, frame: CGRect(x: 10, y: 20, width: 180, height: 100), id: 2)
    let nearRightEdge = Window(pid: 3, frame: CGRect(x: 70, y: -10, width: 125, height: 100), id: 3)
    let leftmost = Window(pid: 4, frame: CGRect(x: -150, y: 0, width: 100, height: 100), id: 4)
    let windows = [nearRightEdge, leftmost, middle, nearLeftEdge]

    let right = rankedCandidates(in: windows, from: middle.frame, toward: .right, focusedWindowID: middle.id)
    let left = rankedCandidates(in: windows, from: middle.frame, toward: .left, focusedWindowID: middle.id)

    #expect(right.map(\.id) == [2, 3])
    #expect(left.map(\.id) == [3, 2, 4])
}

@Test func prefersTheSameColumnBeforeVerticalEdgeOrder() {
    let middle = Window(pid: 1, frame: CGRect(x: 0, y: 0, width: 100, height: 200), id: 1)
    let nearTopEdge = Window(pid: 2, frame: CGRect(x: 400, y: 10, width: 100, height: 180), id: 2)
    let nearBottomEdge = Window(pid: 3, frame: CGRect(x: 10, y: 70, width: 100, height: 125), id: 3)
    let topmost = Window(pid: 4, frame: CGRect(x: 0, y: -150, width: 100, height: 100), id: 4)
    let windows = [nearBottomEdge, topmost, middle, nearTopEdge]

    let down = rankedCandidates(in: windows, from: middle.frame, toward: .down, focusedWindowID: middle.id)
    let up = rankedCandidates(in: windows, from: middle.frame, toward: .up, focusedWindowID: middle.id)

    #expect(down.map(\.id) == [3, 2])
    #expect(up.map(\.id) == [3, 4, 2])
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

@Test(arguments: [
    (Direction.left, Direction.right), (.right, .left), (.up, .down), (.down, .up),
])
func reachesAnOverlappingWindowWithNoDirectRoute(_ direction: Direction, _ reverse: Direction) {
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

@Test(arguments: [Direction.left, .right, .up, .down])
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

@Test(arguments: [
    (Direction.left, Direction.right), (.right, .left), (.up, .down), (.down, .up),
])
func finishesAnEnteredStackDespiteOverlappingNeighbours(_ direction: Direction, _ reverse: Direction) {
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

@Test(arguments: [Direction.left, .right, .up, .down])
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
        let targets = rankedCandidates(in: [source, front] + others, from: source.frame, toward: direction, focusedWindowID: source.id)
        #expect(targets.map(\.id) == [front.id] + others.map(\.id))
    }
    let towardTitleBars: Direction = direction == .left || direction == .right ? .up : .left
    #expect(walk([beside, source, middle, back], toward: towardTitleBars, steps: 2) == [17, 22])
}

@Test(arguments: [Direction.left, .right, .up, .down])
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

@Test(arguments: [Direction.left, .right, .up, .down])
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

@Test(arguments: [Direction.left, .right, .up, .down])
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

    let next = rankedCandidates(in: [first, third, second], from: frame, toward: .right, focusedWindowID: first.id)
    let afterNext = rankedCandidates(in: [second, first, third], from: frame, toward: .right, focusedWindowID: second.id)
    let atEnd = rankedCandidates(in: [third, second, first], from: frame, toward: .right, focusedWindowID: third.id)

    #expect(next.map(\.id) == [2, 3])
    #expect(afterNext.map(\.id) == [3, 1])
    #expect(atEnd.map(\.id) == [1, 2])
}

@Test(arguments: [Direction.left, .right, .up, .down], [false, true])
func visitsStaggeredWindowsOneStepAtATime(_ direction: Direction, _ reverseDepth: Bool) {
    let frame = CGRect(x: 100, y: 100, width: 688, height: 541)
    let step: CGFloat = direction == .left || direction == .up ? -29 : 29
    let front = Window(pid: 1, frame: frame, id: 3)
    let middle = Window(pid: 1, frame: frame.offsetBy(dx: step, dy: step), id: 2)
    let back = Window(pid: 1, frame: frame.offsetBy(dx: 2 * step, dy: 2 * step), id: 1)

    let order = reverseDepth ? [front, back, middle] : [front, middle, back]
    let first = rankedCandidates(in: order, from: frame, toward: direction, focusedWindowID: front.id)
    #expect(first.map(\.id) == [middle.id, back.id])
    let second = rankedCandidates(in: [middle, front, back], from: middle.frame, toward: direction, focusedWindowID: middle.id)
    #expect(second.first?.id == back.id)

    // A genuinely separate window still takes priority over cycling a stack.
    let separate = Window(pid: 2, frame: frame.offsetBy(dx: step * 30, dy: step * 30), id: 4)
    let outside = rankedCandidates(in: [front, middle, separate], from: frame, toward: direction, focusedWindowID: front.id)
    #expect(outside.first?.id == separate.id)
}

@Test(arguments: [Direction.left, .right, .up, .down])
func keepsForwardPeersTogetherAcrossTheStackBoundary(_ direction: Direction) {
    let frame = CGRect(x: 100, y: 100, width: 1000, height: 800)
    let sign: CGFloat = direction == .left || direction == .up ? -1 : 1
    let focused = Window(pid: 1, frame: frame, id: 1)
    let others = [20, 41, 61, 80].enumerated().map { index, distance in
        let offset = sign * CGFloat(distance)
        return Window(pid: 1, frame: frame.offsetBy(dx: offset, dy: offset), id: UInt32(index + 2))
    }

    // Only the first two share the focused stack. The next two form their own stack.
    let forward = rankedCandidates(in: [focused] + others, from: frame, toward: direction, focusedWindowID: focused.id)
    #expect(forward.map(\.id) == [2, 3, 4, 5])
    let reversed = rankedCandidates(in: [focused] + others.reversed(), from: frame, toward: direction, focusedWindowID: focused.id)
    #expect(reversed.map(\.id) == [2, 3, 5, 4])
}

@Test func prefersDirectionalWindowsBeforeCyclingTheStack() {
    let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
    let focused = Window(pid: 1, frame: frame, id: 1)
    let stacked = Window(pid: 2, frame: frame.offsetBy(dx: 10, dy: 0), id: 2)
    let behind = Window(pid: 3, frame: frame.offsetBy(dx: -11, dy: 0), id: 3)
    let ahead = Window(pid: 4, frame: frame.offsetBy(dx: 11, dy: 0), id: 4)

    let ranked = rankedCandidates(
        in: [stacked, behind, ahead, focused],
        from: focused.frame,
        toward: .right,
        focusedWindowID: focused.id
    )

    #expect(ranked.map(\.id) == [4, 2])
}

@Test func wrapsToAnOverlappingWindowAtTheEndOfTheEdgeOrder() {
    let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
    let focused = Window(pid: 1, frame: frame, id: 1)
    let stacked = Window(pid: 2, frame: frame.offsetBy(dx: -10, dy: 0), id: 2)
    let behind = Window(pid: 3, frame: frame.offsetBy(dx: -11, dy: 0), id: 3)

    let ranked = rankedCandidates(
        in: [stacked, behind, focused],
        from: focused.frame,
        toward: .right,
        focusedWindowID: focused.id
    )

    #expect(ranked.map(\.id) == [2])
}

@Test(arguments: [Direction.left, .right, .up, .down], [false, true])
func reachesAnOverlappingWindowThatExtendsPastBothSides(_ direction: Direction, _ largerOverhang: Bool) {
    func orient(_ frame: CGRect) -> CGRect { oriented(frame, toward: direction) }

    let reverse: Direction =
        switch direction {
        case .left: .right
        case .right: .left
        case .up: .down
        case .down: .up
        }
    // Approximate the two screenshot layouts in screen points.
    let outer = largerOverhang ? CGRect(x: 0, y: 62, width: 1304, height: 662) : CGRect(x: 0, y: 29, width: 1695, height: 722)
    let inner = largerOverhang ? CGRect(x: 448, y: 0, width: 688, height: 542) : CGRect(x: 603, y: 0, width: 1024, height: 812)
    let wide = Window(pid: 1, frame: orient(outer), id: 1)
    let narrow = Window(pid: 1, frame: orient(inner), id: 2)

    let outward = rankedCandidates(in: [narrow, wide], from: narrow.frame, toward: direction, focusedWindowID: narrow.id)
    let inward = rankedCandidates(in: [wide, narrow], from: wide.frame, toward: reverse, focusedWindowID: wide.id)

    #expect(outward.map(\.id) == [wide.id])
    #expect(inward.map(\.id) == [narrow.id])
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

    let targets = rankedCandidates(in: [wide, tall], from: wide.frame, toward: direction, focusedWindowID: wide.id)
    let stackTargets = rankedCandidates(in: [wide, tall, peer], from: wide.frame, toward: direction, focusedWindowID: wide.id)

    #expect(targets.map(\.id) == [tall.id])
    #expect(stackTargets.map(\.id) == [peer.id, tall.id])
}

@Test func ranksEachOverlapFallbackAfterAllHigherPriorityCandidates() {
    let focused = Window(pid: 1, frame: CGRect(x: 0, y: 0, width: 100, height: 100), id: 1)
    let normal = Window(pid: 2, frame: CGRect(x: -100, y: 0, width: 50, height: 100), id: 2)
    let center = Window(pid: 3, frame: CGRect(x: -50, y: 10, width: 160, height: 90), id: 3)
    let exposed = Window(pid: 4, frame: CGRect(x: -25, y: 10, width: 150, height: 90), id: 4)

    let ranked = rankedCandidates(
        in: [focused, exposed, center, normal], from: focused.frame, toward: .left, focusedWindowID: focused.id)

    #expect(ranked.map(\.id) == [normal.id, center.id, exposed.id])
}

@Test func overlapFallbackRequiresAnExposedEdgeOrDirectionalCenterShiftAndAlignment() {
    let focused = Window(pid: 1, frame: CGRect(x: 0, y: 0, width: 100, height: 100), id: 1)
    let centered = Window(pid: 1, frame: CGRect(x: -11, y: 10, width: 120, height: 90), id: 2)
    let diagonal = Window(pid: 1, frame: CGRect(x: -60, y: 90, width: 170, height: 100), id: 3)
    let oppositeSide = Window(pid: 1, frame: CGRect(x: -30, y: 10, width: 210, height: 90), id: 4)

    let ranked = rankedCandidates(
        in: [focused, centered, diagonal, oppositeSide], from: focused.frame, toward: .left, focusedWindowID: focused.id)

    #expect(ranked.isEmpty)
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

    let fromFirst = rankedCandidates(
        in: windows, from: first.frame, toward: direction, focusedWindowID: first.id
    )
    let fromSecond = rankedCandidates(
        in: windows, from: second.frame, toward: direction, focusedWindowID: second.id
    )

    #expect(fromFirst.map(\.id) == [second.id, outer.id])
    #expect(fromSecond.map(\.id) == [outer.id, first.id])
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

    let ranked = rankedCandidates(
        in: [earlier, focused, later, enclosing, ahead, flatRightEdge, partial, farther],
        from: frame,
        toward: .right,
        focusedWindowID: focused.id
    )

    #expect(ranked.map(\.id) == [ahead.id, later.id, enclosing.id, farther.id, earlier.id, partial.id])
}

@Test(arguments: [Direction.left, .right, .up, .down], [false, true])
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

    #expect(
        rankedCandidates(
            in: [first, second, small], from: first.frame, toward: direction, focusedWindowID: first.id
        ).first?.id == second.id)
    #expect(
        rankedCandidates(
            in: [second, first, small], from: second.frame, toward: direction, focusedWindowID: second.id
        ).first?.id == small.id)
    #expect(
        rankedCandidates(
            in: [small, second, first], from: small.frame, toward: direction, focusedWindowID: small.id
        ).first?.id == second.id)
}

@Test(arguments: [Direction.left, .right, .up, .down])
func picksTheFrontmostWindowWhenNoneIsFocused(_ direction: Direction) {
    let rear = Window(pid: 1, frame: CGRect(x: 0, y: 0, width: 100, height: 100), id: 1)
    let front = Window(pid: 2, frame: CGRect(x: 100, y: 0, width: 100, height: 100), id: 2)
    let beyondBoth = CGRect(origin: CGPoint(x: 300, y: 300), size: .zero)

    let targets = rankedCandidates(in: [front, rear], from: beyondBoth, toward: direction, focusedWindowID: nil)
    #expect(targets.map(\.id) == [front.id, rear.id])
}

@Test func hasNoCandidatesWhenOnlyTheFocusedWindowIsVisible() {
    let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
    let focused = Window(pid: 1, frame: frame, id: 1)

    let candidates = rankedCandidates(in: [focused], from: frame, toward: .right, focusedWindowID: focused.id)

    #expect(candidates.isEmpty)
}

@Test func staysOnTheCurrentDisplayWhenMovingSidewaysAcrossStackedScreens() {
    let lower = CGRect(x: 0, y: 0, width: 1200, height: 800)
    let upper = lower.offsetBy(dx: 0, dy: -800)
    let focused = Window(pid: 1, frame: CGRect(x: 100, y: 80, width: 180, height: 220), id: 1)
    let remote = Window(pid: 1, frame: CGRect(x: 200, y: -200, width: 180, height: 260), id: 2)
    let near = Window(pid: 1, frame: CGRect(x: 400, y: 70, width: 180, height: 100), id: 3)
    let far = Window(pid: 1, frame: CGRect(x: 700, y: 70, width: 180, height: 100), id: 4)

    let ranked = rankedCandidates(
        in: [far, remote, focused, near],
        from: focused.frame,
        toward: .right,
        focusedWindowID: focused.id,
        displays: [upper, lower]
    )

    #expect(ranked.map(\.id) == [near.id, far.id])
}

@Test func crossesToTheUpperDisplayWhenTheCurrentDisplayHasNoCandidate() {
    let lower = CGRect(x: 0, y: 0, width: 1200, height: 800)
    let upper = lower.offsetBy(dx: 0, dy: -800)
    let focused = Window(pid: 1, frame: CGRect(x: 400, y: 30, width: 200, height: 200), id: 1)
    let below = Window(pid: 1, frame: CGRect(x: 400, y: 300, width: 200, height: 200), id: 2)
    let above = Window(pid: 1, frame: CGRect(x: 400, y: -260, width: 200, height: 200), id: 3)

    let ranked = rankedCandidates(
        in: [below, focused, above],
        from: focused.frame,
        toward: .up,
        focusedWindowID: focused.id,
        displays: [upper, lower]
    )

    #expect(ranked.map(\.id) == [above.id])
}

@Test(arguments: [Optional<CGWindowID>.none, 99])
func prefersThePointerDisplayWithoutAVisibleFocus(_ focusedID: CGWindowID?) {
    let lower = CGRect(x: 0, y: 0, width: 1200, height: 800)
    let upper = lower.offsetBy(dx: 0, dy: -800)
    let near = Window(pid: 1, frame: CGRect(x: 200, y: 100, width: 200, height: 200), id: 1)
    let far = Window(pid: 1, frame: CGRect(x: 400, y: -450, width: 200, height: 200), id: 2)

    let ranked = rankedCandidates(
        in: [near, far],
        from: CGRect(origin: CGPoint(x: 100, y: -300), size: .zero),
        toward: .right,
        focusedWindowID: focusedID,
        displays: [lower, upper]
    )

    #expect(ranked.map(\.id) == [far.id, near.id])
    let emptyDisplay = rankedCandidates(
        in: [near], from: CGRect(origin: CGPoint(x: 100, y: -300), size: .zero),
        toward: .right, focusedWindowID: focusedID, displays: [lower, upper]
    )
    #expect(emptyDisplay.map(\.id) == [near.id])
}

@Test func crossesBetweenOffsetStackedDisplaysBeforeLocalFallbacks() {
    let lower = CGRect(x: 0, y: 0, width: 1800, height: 1169)
    let upper = CGRect(x: -419, y: -1440, width: 2560, height: 1440)
    let focused = Window(pid: 1, frame: CGRect(x: 400, y: 30, width: 200, height: 200), id: 2)
    let stacked = Window(pid: 1, frame: focused.frame, id: 1)
    let enclosing = Window(pid: 1, frame: lower, id: 3)
    let above = Window(pid: 1, frame: CGRect(x: 400, y: -260, width: 200, height: 200), id: 4)
    let windows = [stacked, above, focused, enclosing]

    let up = rankedCandidates(
        in: windows, from: focused.frame, toward: .up,
        focusedWindowID: focused.id, displays: [lower, upper]
    )
    let down = rankedCandidates(
        in: windows, from: above.frame, toward: .down,
        focusedWindowID: above.id, displays: [lower, upper]
    )

    #expect(up.map(\.id) == [above.id, enclosing.id, stacked.id])
    #expect(down.map(\.id) == [enclosing.id, stacked.id, focused.id])
}

@Test func prefersForwardWindowsBeforeCrossingToTheNextDisplay() {
    let left = CGRect(x: 0, y: 0, width: 1200, height: 800)
    let right = left.offsetBy(dx: 1200, dy: 0)
    let focused = Window(pid: 1, frame: CGRect(x: 100, y: 90, width: 200, height: 200), id: 1)
    let local = Window(pid: 1, frame: CGRect(x: 600, y: 90, width: 200, height: 200), id: 2)
    let remote = Window(pid: 1, frame: CGRect(x: 1210, y: 90, width: 200, height: 200), id: 3)

    let ranked = rankedCandidates(
        in: [remote, local, focused], from: focused.frame, toward: .right,
        focusedWindowID: focused.id, displays: [left, right]
    )

    #expect(ranked.map(\.id) == [local.id, remote.id])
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

    let ranked = rankedCandidates(
        in: [farther, otherDisplay, below, focused, beside],
        from: focused.frame, toward: direction,
        focusedWindowID: focused.id, displays: [lower, upper]
    )

    #expect(ranked.map(\.id) == [beside.id, farther.id, below.id])
}

@Test(arguments: [false, true])
func entersAnExternalStackAtTheFrontmostWindow(_ offsetStack: Bool) {
    let source = Window(pid: 1, frame: CGRect(x: 0, y: 0, width: 100, height: 100), id: 1)
    let stack = source.frame.offsetBy(dx: 120, dy: 0)
    let rear = Window(pid: 1, frame: stack, id: 2)
    let frontFrame = offsetStack ? stack.offsetBy(dx: 5, dy: 0) : stack
    let front = Window(pid: 1, frame: frontFrame, id: 3)
    let far = Window(pid: 1, frame: stack.offsetBy(dx: 150, dy: 0), id: 4)

    let ranked = rankedCandidates(
        in: [source, far, front, rear], from: source.frame, toward: .right,
        focusedWindowID: source.id)
    #expect(ranked.map(\.id) == [front.id, rear.id, far.id])
}

@Test(arguments: [Direction.left, .right, .up, .down])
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

@Test(arguments: [Direction.left, .right, .up, .down])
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

    let entering = rankedCandidates(
        in: [inner, front, rear], from: inner.frame, toward: .right,
        focusedWindowID: inner.id)
    #expect(entering.map(\.id) == [front.id, rear.id])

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

@Test(arguments: [Direction.left, .right, .up, .down], [false, true])
func revealsTheCoveredWindowBeforeRepeatingAFilledStack(_ direction: Direction, _ inset: Bool) {
    let reverse: Direction =
        switch direction {
        case .left: .right
        case .right: .left
        case .up: .down
        case .down: .up
        }
    // Start with the measured leftward layout, then mirror or transpose the frames.
    func orient(_ frame: CGRect) -> CGRect { oriented(frame, toward: direction) }

    let codex = Window(pid: 1, frame: orient(CGRect(x: 2, y: 39, width: 1796, height: 1128)), id: 1)
    let terminal = Window(pid: 2, frame: orient(CGRect(x: 2, y: 39, width: 1794, height: 1127)), id: 2)
    let browserFrame = CGRect(x: 605, y: inset ? 34 : 39, width: inset ? 1140 : 1185, height: 1120)
    let browser = Window(pid: 3, frame: orient(browserFrame), id: 3)

    let entering = rankedCandidates(
        in: [browser, codex, terminal], from: browser.frame, toward: direction,
        focusedWindowID: browser.id)
    let fromCodex = rankedCandidates(
        in: [codex, browser, terminal], from: codex.frame, toward: direction,
        focusedWindowID: codex.id, traversal: .init(direction: direction, entryID: codex.id, focusedID: codex.id))
    let fromTerminal = rankedCandidates(
        in: [terminal, codex, browser], from: terminal.frame, toward: direction,
        focusedWindowID: terminal.id, traversal: .init(direction: direction, entryID: codex.id, focusedID: terminal.id))
    let backToBrowser = rankedCandidates(
        in: [terminal, codex, browser], from: terminal.frame, toward: reverse,
        focusedWindowID: terminal.id)

    #expect(entering.first?.id == codex.id)
    #expect(fromCodex.map(\.id) == [terminal.id, browser.id])
    #expect(fromTerminal.map(\.id) == [browser.id, codex.id])
    #expect(backToBrowser.first?.id == browser.id)
}

@Test func largerOverhangLeavesAWindowAsAnIndependentTarget() {
    let front = Window(pid: 1, frame: CGRect(x: 0, y: 40, width: 1800, height: 1120), id: 1)
    let rear = Window(pid: 2, frame: front.frame, id: 2)
    let browser = Window(pid: 3, frame: CGRect(x: 600, y: 20, width: 1193, height: 1120), id: 3)
    let targets = rankedCandidates(
        in: [front, browser, rear], from: front.frame, toward: .left,
        focusedWindowID: front.id, traversal: .init(direction: .left, entryID: front.id, focusedID: front.id))

    #expect(targets.first?.id == browser.id)
}

@Test(arguments: [Direction.right, .left, .down, .up], [false, true])
func ranksNestedWindowsByDirectionalAdvanceThenDepth(_ direction: Direction, _ materiallyAhead: Bool) {
    func orient(_ frame: CGRect) -> CGRect {
        switch direction {
        case .right: frame
        case .left: CGRect(x: -frame.maxX, y: frame.minY, width: frame.width, height: frame.height)
        case .down: CGRect(x: frame.minY, y: frame.minX, width: frame.height, height: frame.width)
        case .up: CGRect(x: frame.minY, y: -frame.maxX, width: frame.height, height: frame.width)
        }
    }

    let front = Window(pid: 1, frame: orient(CGRect(x: 0, y: 47, width: 1796, height: 1128)), id: 1)
    let browserFrame = CGRect(x: materiallyAhead ? 604 : 340, y: 39, width: 1188, height: 1122)
    let browser = Window(pid: 2, frame: orient(browserFrame), id: 2)
    let rear = Window(pid: 3, frame: orient(CGRect(x: 0, y: 39, width: 1794, height: 1127)), id: 3)
    let fromFront = focusPlan(
        in: [front, browser, rear], from: front.frame, toward: direction,
        focusedWindowID: front.id)
    #expect(fromFront.candidates.map(\.id) == [browser.id, rear.id])
    let fromFrontWithRearAboveBrowser = rankedCandidates(
        in: [front, rear, browser], from: front.frame, toward: direction, focusedWindowID: front.id
    )
    let expected = materiallyAhead ? [browser.id, rear.id] : [rear.id, browser.id]
    #expect(fromFrontWithRearAboveBrowser.map(\.id) == expected)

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

@Test(arguments: [Direction.left, .right, .up, .down])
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

@Test(arguments: [Direction.left, .right, .up, .down])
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
    let outward: Direction =
        switch direction {
        case .left: .right
        case .right: .left
        case .up: .down
        case .down: .up
        }
    let exit = focusPlan(
        in: [target, neighbour] + stack.filter { $0.id != target.id }, from: target.frame,
        toward: outward, focusedWindowID: target.id, traversal: inward.traversal(to: target))
    #expect(exit.candidates.first?.id == neighbour.id)

    // Continue through the stagger before leaving for the overlapping neighbour.
    #expect(walk(stack + [neighbour], toward: outward, steps: 3) == [20, 21, 0])
    #expect(walk([stack[0], stack[1], neighbour, stack[2], outer], toward: outward, steps: 3) == [20, 21, 0])
}

@Test(arguments: [Direction.left, .right, .up, .down])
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

@Test(arguments: [Direction.left, .right, .up, .down])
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

private func rankedCandidates(
    in windows: [Window], from frame: CGRect, toward direction: Direction, focusedWindowID: CGWindowID?, displays: [CGRect] = [],
    traversal: WindowHistory.FocusStackTraversal? = nil
) -> [Window] {
    focusPlan(in: windows, from: frame, toward: direction, focusedWindowID: focusedWindowID, displays: displays, traversal: traversal)
        .candidates
}
