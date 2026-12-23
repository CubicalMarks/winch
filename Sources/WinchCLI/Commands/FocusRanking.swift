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

func windowsShareStack(_ first: CGRect, _ second: CGRect) -> Bool {
    let largerArea = max(first.width * first.height, second.width * second.height)
    return overlapArea(first, second) / largerArea >= minimumStackOverlap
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

private func enclosingStackResumption(
    _ traversal: WindowHistory.FocusStackTraversal, from nestedFrame: CGRect,
    in windows: [Window]
) -> (peers: [Window], next: Window)? {
    guard let prior = windows.first(where: { $0.id == traversal.nestedFromPeerID }) else { return nil }

    let peers = windows.filter { windowsShareStack(prior.frame, $0.frame) }
    guard peers.contains(where: { $0.id == traversal.entryID }), peers.contains(where: { isNested(nestedFrame, in: $0.frame) }),
        let next = peerCycle(
            in: edgeOrdered(peers, toward: traversal.direction), at: prior.id, enteredAt: traversal.entryID
        )?.remaining.first
    else { return nil }

    return (peers, next)
}

func nextStackTraversal(
    toward direction: Direction, from focusedID: CGWindowID?, to candidate: Window,
    in windows: [Window], continuing traversal: WindowHistory.FocusStackTraversal?
) -> WindowHistory.FocusStackTraversal? {
    if let focused = windows.first(where: { $0.id == focusedID }) {
        let peers = windows.filter { windowsShareStack($0.frame, focused.frame) }
        if let traversal, let resume = enclosingStackResumption(traversal, from: focused.frame, in: windows),
            resume.next.id == candidate.id
        {
            return .init(
                direction: direction, entryID: traversal.entryID, focusedID: candidate.id,
                visitedNestedIDs: traversal.visitedNestedIDs)
        }
        if windowsShareStack(focused.frame, candidate.frame) {
            guard let traversal else { return nil }
            // Wrapping backwards inside an enclosing window exposes the previous
            // peer again. Start a fresh pass so we visit that strip before exiting.
            let edge = direction.farEdgePosition(of: focused.frame)
            if direction.edgePosition(of: candidate.frame) < direction.edgePosition(of: focused.frame),
                edge - direction.farEdgePosition(of: candidate.frame) >= minimumExposedEdgeDepth,
                windows.contains(where: {
                    direction.farEdgePosition(of: $0.frame) > edge && isNested(focused.frame, in: $0.frame)
                        && isNested(candidate.frame, in: $0.frame)
                })
            {
                return .init(direction: direction, entryID: candidate.id, focusedID: candidate.id)
            }
            let visited = candidate.id == traversal.entryID ? nil : traversal.visitedNestedIDs
            return .init(
                direction: direction, entryID: traversal.entryID, focusedID: candidate.id,
                visitedNestedIDs: visited)
        }
        if peers.count > 1, peers.contains(where: { isNested(candidate.frame, in: $0.frame) }) {
            let orderedPeers = edgeOrdered(peers, toward: direction)
            let entryID = traversal?.entryID ?? orderedPeers[0].id
            let cycle = peerCycle(in: orderedPeers, at: focused.id, enteredAt: entryID)
            if let cycle, !cycle.remaining.isEmpty {
                var visited = traversal?.visitedNestedIDs ?? []
                visited.insert(candidate.id)
                return .init(
                    direction: direction, entryID: entryID, focusedID: candidate.id,
                    nestedFromPeerID: focused.id, visitedNestedIDs: visited)
            }
        }
    }
    return .init(direction: direction, entryID: candidate.id, focusedID: candidate.id)
}

func rankedCandidates(
    in windows: [Window],
    from sourceFrame: CGRect,
    toward direction: Direction,
    focusedWindowID: CGWindowID?,
    displays: [CGRect] = [],
    traversal: WindowHistory.FocusStackTraversal? = nil
) -> [Window] {
    guard let focusedWindowID, let focusedFrame = windows.first(where: { $0.id == focusedWindowID })?.frame else {
        return frontmostCandidates(in: windows, from: sourceFrame, displays: displays)
    }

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

    enum Tier { case adjacent, forward, diagonal, enclosing, shifted, exposed, flush, ignored }
    func classify(_ window: Window) -> Tier {
        if traversal?.visitedNestedIDs?.contains(window.id) == true { return .ignored }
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
            if shared < minimumAlignment { return edge > leading ? .diagonal : .ignored }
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
    let adjacent = targets(.adjacent).sorted { depth($0) < depth($1) }
    let forward = adjacent + targets(.forward) + targets(.diagonal)
    let enclosing = targets(.enclosing).sorted { direction.farEdgePosition(of: $0.frame) < direction.farEdgePosition(of: $1.frame) }
    // A small offset can put peers on opposite sides of the focused edge.
    // Order them together, keeping each slot's original priority.
    let destinations = frontmostStacks(in: forward + enclosing, zOrder: zOrder)
    var pending = (cycle?.remaining ?? [])[...]
    var ranked: [Window] = []
    for target in destinations.prefix(forward.count) {
        // A nested window ahead of the next peer can interrupt the cycle.
        if nested.contains(target.id) {
            if direction.centerPosition(of: target.frame) - center < advance {
                while let peer = pending.first, depth(peer) < depth(target) {
                    ranked.append(pending.removeFirst())
                }
            }
        } else if pending.contains(where: { peer in
            let edge = direction.farEdgePosition(of: peer.frame)
            return edge - far >= minimumExposedEdgeDepth
                && direction.farEdgePosition(of: target.frame) - edge >= minimumExposedEdgeDepth
                && windowsShareStack(peer.frame, target.frame)
        }) {
            // Finish a staggered stack before stepping past its shared window.
            ranked += pending
            pending = []
        }
        ranked.append(target)
    }
    ranked += pending
    let localCount = ranked.count
    ranked += frontmostStacks(in: across, zOrder: zOrder)
    ranked += destinations.dropFirst(forward.count)
    ranked += cycle?.visited ?? []
    if let traversal, let resume = enclosingStackResumption(traversal, from: focusedFrame, in: local) {
        let destination = ranked.firstIndex { target in resume.peers.contains { $0.id == target.id } } ?? localCount
        ranked.removeAll { $0.id == resume.next.id }
        ranked.insert(resume.next, at: destination)
    }
    let shifted = targets(.shifted).sorted { direction.centerPosition(of: $0.frame) < direction.centerPosition(of: $1.frame) }
    let exposed = targets(.exposed).sorted { direction.farEdgePosition(of: $0.frame) > direction.farEdgePosition(of: $1.frame) }
    ranked += frontmostStacks(in: shifted, zOrder: zOrder)
    ranked += frontmostStacks(in: exposed, zOrder: zOrder)
    // With both edges flush, reveal the deepest overlap instead of bouncing back.
    ranked += targets(.flush).sorted { depth($0) > depth($1) }
    guard ranked.isEmpty else { return ranked }

    // At a dead end, reveal the frontmost window covered by the focused one.
    return windows.drop(while: { $0.id != focusedWindowID }).filter { nested.contains($0.id) }
}
