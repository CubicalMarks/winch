import CoreGraphics
import Winch

private let minimumStackOverlap: CGFloat = 0.90
private let minimumNestedOverlap: CGFloat = 0.99
private let minimumAlignment: CGFloat = 0.5
private let minimumCenterAdvanceFraction: CGFloat = 0.10
private let minimumExposedEdgeDepth: CGFloat = 16

private func overlapArea(_ first: CGRect, _ second: CGRect) -> CGFloat {
    let intersection = first.intersection(second)
    return intersection.isNull ? 0 : intersection.width * intersection.height
}

private func sharedFraction(_ first: CGRect, _ second: CGRect) -> CGFloat {
    let largerArea = max(first.width * first.height, second.width * second.height)
    return largerArea > 0 ? overlapArea(first, second) / largerArea : 0
}

func windowsShareStack(_ first: CGRect, _ second: CGRect) -> Bool {
    sharedFraction(first, second) >= minimumStackOverlap
}

// Compare each window directly with the source. Overlapping chains must
// never merge two separate regions of the desktop.
private func sharesRegion(_ first: CGRect, _ second: CGRect) -> Bool {
    sharedFraction(first, second) >= 0.5
}

private func isNested(_ inner: CGRect, in outer: CGRect) -> Bool {
    let innerArea = inner.width * inner.height
    let outerArea = outer.width * outer.height
    guard innerArea > 0, innerArea < outerArea else { return false }

    let overlap = overlapArea(inner, outer)
    return overlap / innerArea >= minimumNestedOverlap && overlap / outerArea < minimumStackOverlap
}

private func frontmostStacks(in candidates: [Window], zOrder: [CGWindowID: Int]) -> [Window] {
    var ranked = candidates
    var grouped = Set<CGWindowID>()
    for (index, window) in candidates.enumerated() where !grouped.contains(window.id) {
        let slots = candidates.indices.dropFirst(index).filter {
            !grouped.contains(candidates[$0].id) && windowsShareStack(window.frame, candidates[$0].frame)
        }
        guard slots.count > 1 else { continue }
        let stack = slots.map { candidates[$0] }.sorted { zOrder[$0.id, default: .max] < zOrder[$1.id, default: .max] }
        for (slot, peer) in zip(slots, stack) {
            ranked[slot] = peer
            grouped.insert(peer.id)
        }
    }
    return ranked
}

private func windowsByDisplay(
    _ windows: [Window],
    from frame: CGRect,
    toward direction: Direction,
    displays: [CGRect]
) -> (local: [Window], across: [Window]) {
    guard displays.count > 1, let current = displayIndex(for: frame, in: displays) else {
        return (windows, [])
    }

    let currentEdge = direction.farEdgePosition(of: displays[current])
    var local: [Window] = []
    var across: [Window] = []
    for window in windows {
        guard let display = displayIndex(for: window.frame, in: displays) else { continue }
        if display == current {
            local.append(window)
        } else if direction.edgePosition(of: displays[display]) >= currentEdge {
            across.append(window)
        }
    }
    return (local, across)
}

private func edgeOrdered(_ windows: [Window], toward direction: Direction) -> [Window] {
    windows.sorted {
        (direction.edgePosition(of: $0.frame), $0.id) < (direction.edgePosition(of: $1.frame), $1.id)
    }
}

private func peerCycle(
    in stack: [Window], at focusedID: CGWindowID, enteredAt entryID: CGWindowID?
) -> (remaining: [Window], visited: [Window])? {
    let entry = stack.firstIndex(where: { $0.id == entryID }) ?? stack.startIndex

    let cycle = Array(stack[entry...]) + stack[..<entry]
    guard let current = cycle.firstIndex(where: { $0.id == focusedID }) else { return nil }
    return (Array(cycle[(current + 1)...]), Array(cycle[..<current]))
}

struct FocusPlan {
    let candidates: [Window]
    let direction: Direction
    var entryID: CGWindowID?
    var cycle: [CGWindowID]?

    func traversal(to target: Window) -> WindowHistory.FocusStackTraversal {
        .init(direction: direction, entryID: entryID ?? target.id, focusedID: target.id, cycle: cycle)
    }
}

func focusPlan(
    in windows: [Window], from sourceFrame: CGRect, toward direction: Direction, focusedWindowID: CGWindowID?,
    displays: [CGRect] = [], traversal stored: WindowHistory.FocusStackTraversal? = nil
) -> FocusPlan {
    let traversal = stored?.direction == direction && stored?.focusedID == focusedWindowID ? stored : nil
    let ranked = rankedCandidates(
        in: windows, from: sourceFrame, toward: direction,
        focusedWindowID: focusedWindowID, displays: displays, traversal: traversal)
    var plan = FocusPlan(candidates: ranked, direction: direction)
    guard let focused = windows.first(where: { $0.id == focusedWindowID }) else { return plan }
    let local = windowsByDisplay(windows, from: focused.frame, toward: direction, displays: displays).local

    if let first = ranked.first, sharesRegion(focused.frame, first.frame) {
        let entry = local.first { $0.id == traversal?.entryID && windowsShareStack(focused.frame, $0.frame) }
        plan.entryID = entry?.id ?? focused.id
    }

    // Find the enclosing stack and its smaller members.
    let outer =
        local.filter { isNested(focused.frame, in: $0.frame) }.max {
            $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height
        } ?? focused
    let peers = local.filter { windowsShareStack(outer.frame, $0.frame) }
    let members = local.filter { window in
        peers.contains { $0.id == window.id || isNested(window.frame, in: $0.frame) }
    }
    let ids = Set(members.map(\.id))
    guard members.count > peers.count else { return plan }
    let outside = ranked.filter { !ids.contains($0.id) }
    // A window beside the stack can overlap a smaller member without extending
    // past the stack itself. Keep it as a fallback throughout the lap.
    let edge = direction.farEdgePosition(of: outer.frame)
    guard outside.allSatisfy({ outer.frame.intersects($0.frame) && direction.farEdgePosition(of: $0.frame) <= edge }) else { return plan }

    if let order = traversal?.cycle, Set(order) == ids, let index = order.firstIndex(of: focused.id) {
        let rotated = order[(index + 1)...] + order[..<index]
        let candidates = rotated.compactMap { id in members.first { $0.id == id } }
        return FocusPlan(candidates: candidates + outside, direction: direction, cycle: order)
    }

    // Visit covered windows before returning to their enclosing window.
    guard let first = ranked.first, ids.contains(first.id) else { return plan }
    var order = [focused] + ranked.filter { ids.contains($0.id) }
    let covered = members.filter { member in !order.contains { $0.id == member.id } }
    let enclosing = order.dropFirst(2).firstIndex { isNested(first.frame, in: $0.frame) }
    order.insert(contentsOf: covered, at: enclosing ?? order.endIndex)
    return FocusPlan(candidates: Array(order.dropFirst()) + outside, direction: direction, cycle: order.map(\.id))
}

func rankedCandidates(
    in windows: [Window],
    from sourceFrame: CGRect,
    toward direction: Direction,
    focusedWindowID: CGWindowID?,
    displays: [CGRect] = [],
    traversal: WindowHistory.FocusStackTraversal? = nil
) -> [Window] {
    guard let focusedWindowID, let focused = windows.first(where: { $0.id == focusedWindowID }) else {
        return frontmostCandidates(in: windows, from: sourceFrame, displays: displays)
    }

    let focusedFrame = focused.frame
    let zOrder = Dictionary(windows.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: min)
    let ordered = edgeOrdered(windows, toward: direction)
    let (local, across) = windowsByDisplay(ordered, from: focusedFrame, toward: direction, displays: displays)

    let groups = Dictionary(grouping: local) { windowsShareStack(focusedFrame, $0.frame) }
    let peers = groups[true] ?? []
    let others = groups[false] ?? []
    let cycle = peerCycle(in: peers, at: focusedWindowID, enteredAt: traversal?.entryID)
    let near = direction.edgePosition(of: focusedFrame)
    // Measuring diagonals from the leading peer keeps tiny offsets within a
    // stack from turning a tile in the next row into the next destination.
    let leading = peers.last.map { direction.edgePosition(of: $0.frame) } ?? near
    let far = direction.farEdgePosition(of: focusedFrame)
    let center = direction.centerPosition(of: focusedFrame)
    let advance = (far - near) * minimumCenterAdvanceFraction
    let horizontal = direction == .left || direction == .right
    func alignment(_ frame: CGRect) -> CGFloat {
        let overlap =
            horizontal
            ? min(frame.maxY, focusedFrame.maxY) - max(frame.minY, focusedFrame.minY)
            : min(frame.maxX, focusedFrame.maxX) - max(frame.minX, focusedFrame.minX)
        let shorter = horizontal ? min(frame.height, focusedFrame.height) : min(frame.width, focusedFrame.width)
        return overlap / shorter
    }
    func depth(_ window: Window) -> Int { zOrder[window.id, default: .max] }
    let nested = Set(others.filter { target in peers.contains { isNested(target.frame, in: $0.frame) } }.map(\.id))

    enum Tier { case adjacent, forward, diagonal, enclosing, offAxis, shifted, exposed, flush, ignored }
    func classify(_ window: Window) -> Tier {
        let frame = window.frame
        let shift = direction.centerPosition(of: frame) - center
        let reach = direction.farEdgePosition(of: frame) - far
        let edge = direction.edgePosition(of: frame)
        let shared = alignment(frame)
        // Allow small size differences when a window straddles the seam between tiles.
        let offset = abs(edge - near) + abs(reach)
        if !focusedFrame.intersection(frame).isEmpty && (offset == 0 || (shared < 1 && offset < minimumExposedEdgeDepth)) { return .flush }
        if edge > near {
            if shift < 0 && nested.contains(window.id) { return .ignored }
            if shared < minimumAlignment {
                guard edge > leading else { return .ignored }
                return peers.count > 1 && !focusedFrame.intersection(frame).isEmpty ? .offAxis : .diagonal
            }
            return edge <= far + minimumExposedEdgeDepth && reach >= minimumExposedEdgeDepth ? .adjacent : .forward
        }
        if reach > 0 && isNested(focusedFrame, in: frame) { return .enclosing }
        guard shared >= minimumAlignment && !focusedFrame.intersection(frame).isEmpty else { return .ignored }
        if shift >= advance { return .shifted }
        if abs(shift) < advance && reach >= minimumExposedEdgeDepth { return .exposed }
        return .ignored
    }

    let tiers = Dictionary(grouping: others, by: classify)
    func targets(_ tier: Tier) -> [Window] { tiers[tier] ?? [] }
    // At the focused edge, move by distance within the current region and
    // by stacking order when choosing a different region.
    let remaining = cycle?.remaining ?? []
    let crossing = remaining.filter { classify($0) == .adjacent }
    let neighbours = targets(.adjacent)
    let front = (crossing + neighbours).min { depth($0) < depth($1) }
    let continuing = local.contains {
        $0.id == traversal?.entryID && $0.id != focusedWindowID && sharesRegion(focusedFrame, $0.frame)
    }
    let stay = continuing || front.map { sharesRegion(focusedFrame, $0.frame) } == true
    let regions = Dictionary(grouping: neighbours) { stay && sharesRegion(focusedFrame, $0.frame) }
    let adjacent = (regions[true] ?? []) + (regions[false] ?? []).sorted { depth($0) < depth($1) }
    let forward = adjacent + targets(.forward) + targets(.diagonal)
    let enclosing = targets(.enclosing).sorted { direction.farEdgePosition(of: $0.frame) < direction.farEdgePosition(of: $1.frame) }
    // A small offset can put peers on opposite sides of the focused edge.
    // Order them together, keeping each slot's original priority.
    let destinations = frontmostStacks(in: forward + enclosing, zOrder: zOrder)
    // Only compare peers with neighbours at the same edge. In open space
    // normal directional navigation still takes precedence over cycling.
    var ranked = stay && !neighbours.isEmpty ? crossing : []
    let promoted = Set(ranked.map(\.id))
    var pending = remaining.filter { !promoted.contains($0.id) }[...]
    for target in destinations.prefix(forward.count) {
        // A nested window ahead of the next peer can interrupt the cycle.
        if nested.contains(target.id), direction.centerPosition(of: target.frame) - center < advance {
            while let peer = pending.first, depth(peer) < depth(target) {
                ranked.append(pending.removeFirst())
            }
        }
        ranked.append(target)
    }
    ranked += pending
    ranked += frontmostStacks(in: across, zOrder: zOrder)
    ranked += destinations.dropFirst(forward.count)
    // An overlapping window mostly off to one side can wait until the stack is exhausted.
    ranked += frontmostStacks(in: targets(.offAxis), zOrder: zOrder)
    // Give covered windows a turn before starting another lap of the same stack.
    if ranked.isEmpty && tiers[.shifted] == nil && tiers[.exposed] == nil && tiers[.flush] == nil {
        ranked += targets(.ignored).filter { nested.contains($0.id) && depth($0) > depth(focused) }.sorted { depth($0) < depth($1) }
    }
    ranked += cycle?.visited ?? []
    let shifted = targets(.shifted).sorted { direction.centerPosition(of: $0.frame) < direction.centerPosition(of: $1.frame) }
    let exposed = targets(.exposed).sorted { direction.farEdgePosition(of: $0.frame) > direction.farEdgePosition(of: $1.frame) }
    ranked += frontmostStacks(in: shifted, zOrder: zOrder)
    ranked += frontmostStacks(in: exposed, zOrder: zOrder)
    // With both edges flush, reveal the deepest overlap instead of bouncing back.
    ranked += targets(.flush).sorted { depth($0) > depth($1) }
    return ranked
}
