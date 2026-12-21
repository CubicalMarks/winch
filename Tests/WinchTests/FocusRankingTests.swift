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

@Test func ordersVerticalMovementByTheRequestedEdge() {
    let middle = Window(pid: 1, frame: CGRect(x: 0, y: 0, width: 100, height: 200), id: 1)
    let nearTopEdge = Window(pid: 2, frame: CGRect(x: 400, y: 10, width: 100, height: 180), id: 2)
    let nearBottomEdge = Window(pid: 3, frame: CGRect(x: 10, y: 70, width: 100, height: 125), id: 3)
    let topmost = Window(pid: 4, frame: CGRect(x: 0, y: -150, width: 100, height: 100), id: 4)
    let windows = [nearBottomEdge, topmost, middle, nearTopEdge]

    let down = rankedCandidates(in: windows, from: middle.frame, toward: .down, focusedWindowID: middle.id)
    let up = rankedCandidates(in: windows, from: middle.frame, toward: .up, focusedWindowID: middle.id)

    #expect(down.map(\.id) == [2, 3])
    #expect(up.map(\.id) == [3, 2, 4])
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
    func orient(_ frame: CGRect) -> CGRect {
        switch direction {
        case .left: frame
        case .right: CGRect(x: -frame.maxX, y: frame.minY, width: frame.width, height: frame.height)
        case .up: CGRect(x: frame.minY, y: frame.minX, width: frame.height, height: frame.width)
        case .down: CGRect(x: frame.minY, y: -frame.maxX, width: frame.height, height: frame.width)
        }
    }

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
    #expect(fromSecond.map(\.id) == [outer.id])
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

@Test func visitsTheRestOfTheStackAfterEnteringAtTheLastWindowInStableOrder() {
    let stack = CGRect(x: 0, y: 0, width: 1000, height: 600)
    let rear = Window(pid: 1, frame: stack, id: 1)
    let middle = Window(pid: 1, frame: stack, id: 2)
    let front = Window(pid: 1, frame: stack, id: 3)
    let inner = Window(pid: 1, frame: CGRect(x: 425, y: 100, width: 300, height: 300), id: 4)
    let entry = rankedCandidates(
        in: [inner, front, middle, rear], from: inner.frame, toward: .right,
        focusedWindowID: inner.id)
    #expect(entry.first?.id == front.id)

    let first = rankedCandidates(
        in: [front, middle, rear, inner], from: stack, toward: .right,
        focusedWindowID: front.id, stackEntryID: front.id)
    let second = rankedCandidates(
        in: [rear, front, middle, inner], from: stack, toward: .right,
        focusedWindowID: rear.id, stackEntryID: front.id)
    let third = rankedCandidates(
        in: [middle, rear, front, inner], from: stack, toward: .right,
        focusedWindowID: middle.id, stackEntryID: front.id)

    #expect(first.first?.id == rear.id)
    #expect(second.first?.id == middle.id)
    #expect(third.first?.id == inner.id)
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

    let fromFront = rankedCandidates(
        in: [front, inner, rear], from: stack, toward: .right,
        focusedWindowID: front.id, stackEntryID: front.id)
    let fromRear = rankedCandidates(
        in: [rear, front, inner], from: stack, toward: .right,
        focusedWindowID: rear.id, stackEntryID: front.id)
    #expect(fromFront.first?.id == rear.id)
    #expect(fromRear.first?.id == front.id)
}

@Test(arguments: [Direction.up, .down])
func finishesAnEnteredOffsetStackBeforeLeavingForAPartlyExposedWindow(_ direction: Direction) {
    let aligned = CGRect(x: 0, y: 0, width: 900, height: 600)
    let rear = Window(pid: 1, frame: aligned, id: 1)
    let entry = Window(pid: 2, frame: aligned, id: 2)
    let offset = Window(pid: 3, frame: aligned.offsetBy(dx: 10, dy: 0), id: 3)
    let innerY: CGFloat = direction == .up ? 100 : 190
    let inner = Window(pid: 4, frame: CGRect(x: 0, y: innerY, width: 240, height: 310), id: 4)

    let fromInner = rankedCandidates(
        in: [inner, offset, entry, rear], from: inner.frame, toward: direction,
        focusedWindowID: inner.id)
    let fromEntry = rankedCandidates(
        in: [entry, offset, rear, inner], from: entry.frame, toward: direction,
        focusedWindowID: entry.id, stackEntryID: entry.id)
    let fromOffset = rankedCandidates(
        in: [offset, entry, rear, inner], from: offset.frame, toward: direction,
        focusedWindowID: offset.id, stackEntryID: entry.id)
    let fromRear = rankedCandidates(
        in: [rear, offset, entry, inner], from: rear.frame, toward: direction,
        focusedWindowID: rear.id, stackEntryID: entry.id)

    #expect(fromInner.first?.id == entry.id)
    #expect(fromEntry.first?.id == offset.id)
    #expect(fromOffset.first?.id == rear.id)
    #expect(fromRear.first?.id == inner.id)
}

@Test(arguments: [Direction.left, .right, .up, .down], [false, true])
func staysInAFilledStackWhenMovingAwayFromANestedWindow(_ direction: Direction, _ inset: Bool) {
    let reverse: Direction =
        switch direction {
        case .left: .right
        case .right: .left
        case .up: .down
        case .down: .up
        }
    // Start with the measured leftward layout, then mirror or transpose the frames.
    func orient(_ frame: CGRect) -> CGRect {
        switch direction {
        case .left: frame
        case .right: CGRect(x: -frame.maxX, y: frame.minY, width: frame.width, height: frame.height)
        case .up: CGRect(x: frame.minY, y: frame.minX, width: frame.height, height: frame.width)
        case .down: CGRect(x: frame.minY, y: -frame.maxX, width: frame.height, height: frame.width)
        }
    }

    let codex = Window(pid: 1, frame: orient(CGRect(x: 2, y: 39, width: 1796, height: 1128)), id: 1)
    let terminal = Window(pid: 2, frame: orient(CGRect(x: 2, y: 39, width: 1794, height: 1127)), id: 2)
    let browserFrame = CGRect(x: 605, y: inset ? 34 : 39, width: inset ? 1140 : 1185, height: 1120)
    let browser = Window(pid: 3, frame: orient(browserFrame), id: 3)

    let entering = rankedCandidates(
        in: [browser, codex, terminal], from: browser.frame, toward: direction,
        focusedWindowID: browser.id)
    let fromCodex = rankedCandidates(
        in: [codex, browser, terminal], from: codex.frame, toward: direction,
        focusedWindowID: codex.id, stackEntryID: codex.id)
    let fromTerminal = rankedCandidates(
        in: [terminal, codex, browser], from: terminal.frame, toward: direction,
        focusedWindowID: terminal.id, stackEntryID: codex.id)
    let backToBrowser = rankedCandidates(
        in: [terminal, codex, browser], from: terminal.frame, toward: reverse,
        focusedWindowID: terminal.id)

    #expect(entering.first?.id == codex.id)
    #expect(fromCodex.map(\.id) == [terminal.id])
    #expect(fromTerminal.map(\.id) == [codex.id])
    #expect(backToBrowser.first?.id == browser.id)
}

@Test func largerOverhangLeavesAWindowAsAnIndependentTarget() {
    let front = Window(pid: 1, frame: CGRect(x: 0, y: 40, width: 1800, height: 1120), id: 1)
    let rear = Window(pid: 2, frame: front.frame, id: 2)
    let browser = Window(pid: 3, frame: CGRect(x: 600, y: 20, width: 1193, height: 1120), id: 3)
    let targets = rankedCandidates(
        in: [front, browser, rear], from: front.frame, toward: .left,
        focusedWindowID: front.id, stackEntryID: front.id)

    #expect(targets.first?.id == browser.id)
}

@Test(arguments: [Direction.right, .left, .down, .up], [false, true])
func ranksNestedWindowsByDirectionalAdvanceThenDepth(_ direction: Direction, _ materiallyAhead: Bool) throws {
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
    let fromFront = rankedCandidates(
        in: [front, browser, rear], from: front.frame, toward: direction,
        focusedWindowID: front.id)
    #expect(fromFront.map(\.id) == [browser.id, rear.id])
    let fromFrontWithRearAboveBrowser = rankedCandidates(
        in: [front, rear, browser], from: front.frame, toward: direction, focusedWindowID: front.id
    )
    let expected = materiallyAhead ? [browser.id, rear.id] : [rear.id, browser.id]
    #expect(fromFrontWithRearAboveBrowser.map(\.id) == expected)

    let fromBrowser = [browser, front, rear]
    let nested = try #require(
        nextStackTraversal(
            toward: direction, from: front.id, to: browser, in: [front, browser, rear], continuing: nil
        ))
    let resume = rankedCandidates(
        in: fromBrowser, from: browser.frame, toward: direction,
        focusedWindowID: browser.id, traversal: nested)
    #expect(resume.first?.id == rear.id)

    let resumed = try #require(
        nextStackTraversal(
            toward: direction, from: browser.id, to: rear, in: fromBrowser, continuing: nested
        ))
    let wrap = rankedCandidates(
        in: [rear, browser, front], from: rear.frame, toward: direction,
        focusedWindowID: rear.id, traversal: resumed)
    #expect(wrap.first?.id == front.id)
}
