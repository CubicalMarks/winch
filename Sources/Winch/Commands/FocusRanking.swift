import CoreGraphics

func windowsShareStack(_ a: CGRect, _ b: CGRect) -> Bool {
    let intersection = a.intersection(b)
    guard !intersection.isNull else { return false }

    let overlap = intersection.width * intersection.height
    let largerArea = max(a.width * a.height, b.width * b.height)
    return overlap / largerArea >= 0.90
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

func rankedCandidates(
    in windows: [Window],
    from sourceFrame: CGRect,
    toward direction: Direction,
    focusedWindowID: CGWindowID?,
    displays: [CGRect] = [],
    stackEntryID: CGWindowID? = nil
) -> [Window] {
    // Desktop supplies windows in Core Graphics' front-to-back order.
    let zOrder = Dictionary(windows.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: min)
    let ordered = windows.sorted { first, second in
        let firstEdge = direction.edgePosition(of: first.frame)
        let secondEdge = direction.edgePosition(of: second.frame)
        if firstEdge == secondEdge {
            return first.id < second.id
        }
        return firstEdge < secondEdge
    }

    let focusedFrame = ordered.first { $0.id == focusedWindowID }?.frame ?? sourceFrame
    let (local, across) = windowsByDisplay(ordered, from: focusedFrame, toward: direction, displays: displays)

    if let focusedWindowID,
       let index = local.firstIndex(where: { $0.id == focusedWindowID }) {
        let ahead = local[(index + 1)...]
        let behind = local[..<index]
        let isStacked = { (window: Window) in windowsShareStack(focusedFrame, window.frame) }

        let focusedFarEdge = direction.farEdgePosition(of: focusedFrame)
        let enclosing = behind.filter { window in
            window.frame.contains(focusedFrame)
                && direction.farEdgePosition(of: window.frame) > focusedFarEdge
                && !isStacked(window)
        }
        var enclosingByDistance = enclosing.sorted {
            direction.farEdgePosition(of: $0.frame) < direction.farEdgePosition(of: $1.frame)
        }
        if let nearest = enclosingByDistance.first {
            let isInNearestStack = { (window: Window) in windowsShareStack(nearest.frame, window.frame) }
            // Keep the nearest enclosing stack ahead of other enclosing windows.
            enclosingByDistance = enclosing.filter(isInNearestStack)
                + enclosingByDistance.filter { !isInNearestStack($0) }
        }

        var remainingStack = ahead.filter(isStacked)
        var visitedStack = behind.filter(isStacked)
        let stack = visitedStack + [local[index]] + remainingStack
        let alignedEdgeTolerance: CGFloat = 16
        var directional = ahead.filter { target in
            guard !isStacked(target) else { return false }
            guard stack.count > 1 else { return true }

            // A nested window flush with the entry edge is on the other side of the stack.
            return !stack.contains { member in
                member.frame.contains(target.frame)
                    && direction.edgePosition(of: target.frame) - direction.edgePosition(of: member.frame)
                        <= alignedEdgeTolerance
                    && direction.farEdgePosition(of: member.frame) - direction.farEdgePosition(of: target.frame)
                        > alignedEdgeTolerance
            }
        }
        if direction == .left || direction == .right {
            let bySharedRow = Dictionary(grouping: directional) { window in
                let frame = window.frame
                let overlap = min(focusedFrame.maxY, frame.maxY) - max(focusedFrame.minY, frame.minY)
                return overlap >= min(focusedFrame.height, frame.height) / 2
            }
            directional = (bySharedRow[true] ?? []) + (bySharedRow[false] ?? [])
        }
        var containingFrames = [focusedFrame]
        if let stackEntryID {
            if let entry = stack.firstIndex(where: { $0.id == stackEntryID }) {
                // Keep the stable edge and ID order, starting at the member we entered.
                let cycle = Array(stack[entry...]) + stack[..<entry]
                if let current = cycle.firstIndex(where: { $0.id == focusedWindowID }) {
                    remainingStack = Array(cycle[(current + 1)...])
                    visitedStack = Array(cycle[..<current])
                    // Offset members can expose a window that another member fully encloses.
                    containingFrames = stack.map(\.frame)
                }
            }
        }

        let stackInsertion = directional.firstIndex { target in
            containingFrames.contains { $0.contains(target.frame) }
        } ?? directional.endIndex

        // An edge tie can split the same stack between the forward and enclosing slots.
        let localTargets = frontmostStacks(in: directional + enclosingByDistance, zOrder: zOrder)
        let enclosingStart = directional.count
        return Array(localTargets[..<stackInsertion])
            + remainingStack
            + localTargets[stackInsertion..<enclosingStart]
            + frontmostStacks(in: across, zOrder: zOrder)
            + localTargets[enclosingStart...]
            + visitedStack
    }

    let sourceEdge = direction.edgePosition(of: sourceFrame)
    let start = local.firstIndex { direction.edgePosition(of: $0.frame) >= sourceEdge }
        ?? local.endIndex
    return frontmostStacks(in: local[start...], zOrder: zOrder)
        + frontmostStacks(in: across, zOrder: zOrder)
}
