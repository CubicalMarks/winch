import CoreGraphics
import Winch

private let minimumStackOverlap: CGFloat = 0.90
private let minimumNestedOverlap: CGFloat = 0.99
private let minimumSharedRowOverlap: CGFloat = 0.5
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

private func frontmostStacks(
    in candidates: some Collection<Window>, zOrder: [CGWindowID: Int]
) -> [Window] {
    let edgeOrder = Array(candidates)
    var ranked = edgeOrder
    var grouped = Set<Int>()

    for index in edgeOrder.indices where !grouped.contains(index) {
        let stackSlots = edgeOrder.indices.dropFirst(index + 1).filter {
            !grouped.contains($0) && windowsShareStack(edgeOrder[index].frame, edgeOrder[$0].frame)
        }
        guard !stackSlots.isEmpty else { continue }
        grouped.formUnion(stackSlots)

        // Reorder only the positions this stack already occupies.
        let slots = [index] + stackSlots
        let frontToBack = slots.map { edgeOrder[$0] }.sorted {
            zOrder[$0.id, default: Int.max] < zOrder[$1.id, default: Int.max]
        }
        for (slot, window) in zip(slots, frontToBack) {
            ranked[slot] = window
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
    windows.sorted { first, second in
        let firstEdge = direction.edgePosition(of: first.frame)
        let secondEdge = direction.edgePosition(of: second.frame)
        if firstEdge == secondEdge {
            return first.id < second.id
        }
        return firstEdge < secondEdge
    }
}

private func peerCycle(
    in stack: [Window], at focusedID: CGWindowID, enteredAt entryID: CGWindowID?
) -> (remaining: [Window], visited: [Window])? {
    guard let entry = stack.firstIndex(where: { $0.id == entryID }) else { return nil }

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
    guard peers.contains(where: { isNested(nestedFrame, in: $0.frame) }),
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
    stackEntryID: CGWindowID? = nil,
    traversal: WindowHistory.FocusStackTraversal? = nil
) -> [Window] {
    guard let focusedWindowID, let focusedFrame = windows.first(where: { $0.id == focusedWindowID })?.frame else {
        return frontmostCandidates(in: windows, from: sourceFrame, displays: displays)
    }

    let zOrder = Dictionary(windows.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: min)
    let ordered = edgeOrdered(windows, toward: direction)
    let (local, across) = windowsByDisplay(ordered, from: focusedFrame, toward: direction, displays: displays)

    if let index = local.firstIndex(where: { $0.id == focusedWindowID }) {
        let ahead = local[(index + 1)...]
        let behind = local[..<index]
        let isStacked = { (window: Window) in windowsShareStack(focusedFrame, window.frame) }

        let focusedFarEdge = direction.farEdgePosition(of: focusedFrame)
        let enclosing = behind.filter { window in
            isNested(focusedFrame, in: window.frame)
                && direction.farEdgePosition(of: window.frame) > focusedFarEdge
        }
        var enclosingByDistance = enclosing.sorted {
            direction.farEdgePosition(of: $0.frame) < direction.farEdgePosition(of: $1.frame)
        }
        if let nearest = enclosingByDistance.first {
            let isInNearestStack = { (window: Window) in windowsShareStack(nearest.frame, window.frame) }
            // Keep the nearest enclosing stack ahead of other enclosing windows.
            enclosingByDistance =
                enclosing.filter(isInNearestStack)
                + enclosingByDistance.filter { !isInNearestStack($0) }
        }

        var remainingStack = ahead.filter(isStacked)
        var visitedStack = behind.filter(isStacked)
        let stack = visitedStack + [local[index]] + remainingStack
        let isNestedInStack = { (target: Window) in stack.contains { isNested(target.frame, in: $0.frame) } }
        let focusedCenter = direction.centerPosition(of: focusedFrame)
        var directional = ahead.filter { target in
            guard !isStacked(target), traversal?.visitedNestedIDs?.contains(target.id) != true else { return false }
            // A nested window can have a forward edge even when its center is behind us.
            return !isNestedInStack(target) || direction.centerPosition(of: target.frame) >= focusedCenter
        }
        let isHorizontal = direction == .left || direction == .right
        if isHorizontal {
            let bySharedRow = Dictionary(grouping: directional) { window in
                let frame = window.frame
                let overlap = min(focusedFrame.maxY, frame.maxY) - max(focusedFrame.minY, frame.minY)
                return overlap >= min(focusedFrame.height, frame.height) * minimumSharedRowOverlap
            }
            directional = (bySharedRow[true] ?? []) + (bySharedRow[false] ?? [])
        }
        let entryID = traversal?.entryID ?? stackEntryID
        if let cycle = peerCycle(in: stack, at: focusedWindowID, enteredAt: entryID) {
            remainingStack = cycle.remaining
            visitedStack = cycle.visited
        }

        // A target outside the focused stack can still overlap a peer on the way to it.
        let stackInsertion =
            directional.firstIndex { target in
                if isNestedInStack(target) { return true }
                let edge = direction.farEdgePosition(of: target.frame)
                return remainingStack.contains { peer in
                    let peerEdge = direction.farEdgePosition(of: peer.frame)
                    return peerEdge - focusedFarEdge >= minimumExposedEdgeDepth
                        && edge - peerEdge >= minimumExposedEdgeDepth
                        && windowsShareStack(peer.frame, target.frame)
                }
            } ?? directional.endIndex

        // An edge tie can split the same stack between the forward and enclosing slots.
        let localTargets = frontmostStacks(in: directional + enclosingByDistance, zOrder: zOrder)
        let enclosingStart = directional.count
        var afterStack = localTargets[stackInsertion..<enclosingStart]
        var stackTargets: [Window] = []
        let axisLength = focusedFarEdge - direction.edgePosition(of: focusedFrame)
        let materialAdvance = axisLength * minimumCenterAdvanceFraction
        if !remainingStack.isEmpty {
            let nestedTargets = afterStack.prefix(while: isNestedInStack)
            stackTargets = nestedTargets.filter {
                direction.centerPosition(of: $0.frame) - focusedCenter >= materialAdvance
            }
            let promoted = Set(stackTargets.map(\.id))
            afterStack = afterStack.filter { !promoted.contains($0.id) }[...]
        }

        for peer in remainingStack {
            // For a small directional shift, prefer a nested window in front of the next stable peer.
            while let target = afterStack.first, isNestedInStack(target),
                zOrder[target.id, default: Int.max] < zOrder[peer.id, default: Int.max]
            {
                stackTargets.append(target)
                afterStack = afterStack.dropFirst()
            }
            stackTargets.append(peer)
        }

        let localForward = Array(localTargets[..<stackInsertion]) + stackTargets + afterStack
        var ranked =
            localForward + frontmostStacks(in: across, zOrder: zOrder)
            + localTargets[enclosingStart...] + visitedStack
        if let traversal, let resume = enclosingStackResumption(traversal, from: focusedFrame, in: local) {
            let destination =
                ranked.firstIndex { target in resume.peers.contains { $0.id == target.id } }
                ?? localForward.count
            if let position = ranked.firstIndex(where: { $0.id == resume.next.id }) {
                ranked.remove(at: position)
            }
            ranked.insert(resume.next, at: destination)
        }
        // Keep the lower tiers available if every higher-ranked window fails to focus.
        let rankedIDs = Set(ranked.map(\.id))
        let overlapping = behind.filter { target in
            guard !rankedIDs.contains(target.id), traversal?.visitedNestedIDs?.contains(target.id) != true else { return false }
            let overlap = focusedFrame.intersection(target.frame)
            guard !overlap.isEmpty else { return false }
            let sharedLength = isHorizontal ? overlap.height : overlap.width
            let shorterLength = isHorizontal ? min(focusedFrame.height, target.frame.height) : min(focusedFrame.width, target.frame.width)
            return sharedLength >= shorterLength * minimumSharedRowOverlap
        }
        let centerTargets = overlapping.filter {
            direction.centerPosition(of: $0.frame) - focusedCenter >= materialAdvance
        }.sorted {
            direction.centerPosition(of: $0.frame) < direction.centerPosition(of: $1.frame)
        }
        // Aligned centers can still leave a substantial strip beyond the focused edge.
        let exposedTargets = overlapping.filter {
            abs(direction.centerPosition(of: $0.frame) - focusedCenter) < materialAdvance
                && direction.farEdgePosition(of: $0.frame) - focusedFarEdge >= minimumExposedEdgeDepth
        }.sorted {
            direction.farEdgePosition(of: $0.frame) > direction.farEdgePosition(of: $1.frame)
        }
        return ranked + frontmostStacks(in: centerTargets, zOrder: zOrder) + frontmostStacks(in: exposedTargets, zOrder: zOrder)
    }

    return []
}
