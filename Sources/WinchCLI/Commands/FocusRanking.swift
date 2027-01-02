import CoreGraphics
import Winch

private let edgeMarginPoints: CGFloat = 16

private struct Overlap {
    private static let nearbyFractionOfLarger: CGFloat = 0.5
    private static let stackFractionOfLarger: CGFloat = 0.9
    private static let containedFractionOfInner: CGFloat = 0.99

    let area: CGFloat
    private let fraction: CGFloat

    init(_ a: CGRect, _ b: CGRect) {
        let shared = a.intersection(b)
        area = shared.width * shared.height
        let larger = max(a.width * a.height, b.width * b.height)
        fraction = larger > 0 ? area / larger : 0
    }

    var nearby: Bool { fraction >= Self.nearbyFractionOfLarger }
    var sameStack: Bool { fraction >= Self.stackFractionOfLarger }

    // Stack peers are never treated as nested windows.
    func contains(_ inner: CGRect) -> Bool {
        let innerArea = inner.width * inner.height
        return innerArea > 0 && area >= Self.containedFractionOfInner * innerArea && !sameStack
    }
}

private func contains(_ outer: CGRect, _ inner: CGRect) -> Bool {
    Overlap(outer, inner).contains(inner)
}

private func frontmostStacks(in candidates: [Window], zOrder: [CGWindowID: Int]) -> [Window] {
    var ranked = candidates
    var grouped = Set<CGWindowID>()
    for (index, window) in candidates.enumerated() where !grouped.contains(window.id) {
        let slots = candidates.indices.dropFirst(index).filter {
            !grouped.contains(candidates[$0].id) && Overlap(window.frame, candidates[$0].frame).sameStack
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

private func alignment(_ a: CGRect, _ b: CGRect, toward direction: Direction) -> CGFloat {
    let horizontal = direction == .left || direction == .right
    let span = horizontal ? min(a.maxY, b.maxY) - max(a.minY, b.minY) : min(a.maxX, b.maxX) - max(a.minX, b.minX)
    return span / (horizontal ? min(a.height, b.height) : min(a.width, b.width))
}

struct FocusPlan {
    var candidates: [Window]
    let direction: Direction
    var origin: (frame: CGRect, entryID: CGWindowID, local: [Window])?
    var cycle: [CGWindowID]?

    func traversal(to target: Window) -> WindowHistory.FocusStackTraversal {
        // Accessibility may have skipped one or more candidates before reaching this target.
        var entryID = target.id
        if let origin {
            let overlap = Overlap(origin.frame, target.frame)
            if overlap.nearby && (overlap.sameStack || !hasPeer(target, in: origin.local)) {
                entryID = origin.entryID
            }
        }
        let lap = cycle?.contains(target.id) == true ? cycle : nil
        return .init(direction: direction, entryID: entryID, focusedID: target.id, cycle: lap)
    }
}

func focusPlan(
    in windows: [Window], from sourceFrame: CGRect, toward direction: Direction, focusedWindowID: CGWindowID?,
    displays: [CGRect] = [], traversal stored: WindowHistory.FocusStackTraversal? = nil
) -> FocusPlan {
    guard let focus = windows.first(where: { $0.id == focusedWindowID }) else {
        return FocusPlan(candidates: frontmostCandidates(in: windows, from: sourceFrame, displays: displays), direction: direction)
    }
    let history = stored?.direction == direction && stored?.focusedID == focus.id ? stored : nil
    let frame = focus.frame
    let (local, across) = windowsByDisplay(windows, from: frame, toward: direction, displays: displays)
    let depth = Dictionary(windows.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: min)
    var plan = directionalPlan(local, focus, direction, depth, across: across, history: history)
    if let index = overlookedCandidate(in: plan, across: across, depth: depth) {
        let candidate = plan.candidates.remove(at: index)
        plan.candidates.insert(candidate, at: 0)
    }
    return plan
}

private func overlookedCandidate(
    in plan: FocusPlan, across: [Window], depth: [CGWindowID: Int]
) -> Int? {
    guard let (frame, _, local) = plan.origin else { return nil }
    // Preserve the display boundary even when local fallbacks follow the other display.
    let ranked = across.isEmpty ? plan.candidates[...] : plan.candidates.prefix { w in !across.contains { $0.id == w.id } }
    guard let winner = ranked.first else { return nil }
    let overlap = Overlap(frame, winner.frame)
    guard !overlap.nearby, !overlap.contains(winner.frame), !overlap.contains(frame) else { return nil }

    let direction = plan.direction
    let far = direction.farEdgePosition(of: frame)
    for index in ranked.indices.dropFirst() {
        let candidate = ranked[index]
        let b = candidate.frame
        guard alignment(frame, b, toward: direction) > 0, direction.farEdgePosition(of: b) > far,
            b.intersects(frame) || b.intersects(winner.frame)
        else { continue }
        let shared = Overlap(frame, b)
        guard !shared.nearby, !shared.contains(frame), !hasPeer(candidate, in: local) else { continue }

        // Check just the first alternative. Keep the normal order if another move selects it.
        for source in local where source.id != candidate.id {
            for dir in [Direction.left, .right, .up, .down] where dir.farEdgePosition(of: b) > dir.edgePosition(of: source.frame) {
                if directionalPlan(local, source, dir, depth).candidates.first?.id == candidate.id { return nil }
            }
        }
        return index
    }
    return nil
}

private func hasPeer(_ window: Window, in local: [Window]) -> Bool {
    local.contains { $0.id != window.id && Overlap($0.frame, window.frame).sameStack }
}

private func directionalPlan(
    _ local: [Window], _ focus: Window, _ direction: Direction, _ depth: [CGWindowID: Int], across: [Window] = [],
    history: WindowHistory.FocusStackTraversal? = nil
) -> FocusPlan {
    let frame = focus.frame
    let near = direction.edgePosition(of: frame)
    let far = direction.farEdgePosition(of: frame)
    let center = direction.centerPosition(of: frame)
    func edge(_ w: Window) -> CGFloat { direction.edgePosition(of: w.frame) }
    func end(_ w: Window) -> CGFloat { direction.farEdgePosition(of: w.frame) }
    let minimumCrossAxisOverlap: CGFloat = 0.5
    func aligned(_ w: Window) -> Bool { alignment(frame, w.frame, toward: direction) >= minimumCrossAxisOverlap }
    func nearby(_ w: Window) -> Bool { Overlap(frame, w.frame).nearby }
    func crosses(_ w: Window) -> Bool { edge(w) <= far + edgeMarginPoints && end(w) >= far + edgeMarginPoints }
    func byEdge(_ a: Window, _ b: Window) -> Bool { (edge(a), a.id) < (edge(b), b.id) }

    var peers: [Window] = []
    var others: [(Window, Overlap)] = []
    for window in local {
        let overlap = Overlap(frame, window.frame)
        if overlap.sameStack { peers.append(window) } else { others.append((window, overlap)) }
    }
    peers.sort(by: byEdge)
    let leading = peers.last.map(edge) ?? near
    let start = history?.cycle == nil ? peers.firstIndex { $0.id == history?.entryID } : nil
    let entry = start ?? 0
    let order = peers[entry...] + peers[..<entry]
    let wrap = order.prefix { $0.id != focus.id }
    let pending = order.dropFirst(wrap.count + 1)

    // Follow the closest edges within the current region, and depth between regions.
    let front = local.first { edge($0) > near && aligned($0) && crosses($0) }
    let continuing = local.contains { $0.id == history?.entryID && $0.id != focus.id && nearby($0) }
    let stay = continuing || front.map(nearby) == true
    let centerAdvanceFraction: CGFloat = 0.1
    let advance = (far - near) * centerAdvanceFraction
    func shift(_ w: Window) -> CGFloat { direction.centerPosition(of: w.frame) - center }

    var ahead = [(window: Window, priority: (Int, CGFloat))]()
    var enclosing = [Window]()
    var fallback = [(window: Window, distance: CGFloat)]()
    var flush = [Window]()
    for (w, overlap) in others {
        let overlaps = overlap.area > 0
        if overlaps && abs(edge(w) - near) + abs(end(w) - far) < edgeMarginPoints {
            flush.append(w)
        } else if edge(w) > near {
            if overlap.contains(w.frame) && shift(w) < 0 { continue }
            let priority: (Int, CGFloat)
            if !aligned(w) {
                guard edge(w) > leading else { continue }
                if overlaps && peers.count > 1 {
                    enclosing.append(w)
                    continue
                }
                priority = (3, edge(w))
            } else if !crosses(w) {
                priority = (2, edge(w))
            } else if stay && overlap.nearby {
                priority = (0, edge(w))
            } else {
                priority = (1, CGFloat(depth[w.id, default: 0]))
            }
            ahead.append((w, priority))
        } else if overlap.contains(frame) {
            if end(w) > far { enclosing.append(w) }
        } else if overlaps && aligned(w) && (shift(w) >= advance || (shift(w) > -advance && crosses(w))) {
            fallback.append((w, shift(w) >= advance ? shift(w) : .infinity))
        }
    }
    ahead.sort { $0.priority < $1.priority }
    enclosing.sort { end($0) < end($1) }
    let targets = frontmostStacks(in: ahead.map(\.window) + enclosing, zOrder: depth)
    // Finish an entered stack before leaving its region. Otherwise only
    // peers crossing the same edge compete with directional neighbours.
    let first = ahead.first?.window
    let finish = start != nil && first.map { nearby($0) && !crosses($0) } != true
    let moving = stay && first.map { aligned($0) && crosses($0) } == true
    func promote(_ w: Window) -> Bool { finish || (moving && edge(w) > near && crosses(w)) }
    var ranked = pending.filter(promote)
    var remaining = pending.filter { !promote($0) }[...]
    for target in targets.prefix(ahead.count) {
        if contains(frame, target.frame) && shift(target) < advance {
            while let peer = remaining.first, depth[peer.id, default: 0] < depth[target.id, default: 0] {
                ranked.append(remaining.removeFirst())
            }
        }
        ranked.append(target)
    }
    ranked += remaining
    ranked += frontmostStacks(in: across.sorted(by: byEdge), zOrder: depth)
    ranked += targets.dropFirst(ahead.count)
    ranked += wrap
    ranked += fallback.sorted { ($0.distance, -end($0.window)) < ($1.distance, -end($1.window)) }.map(\.window)
    ranked += flush.reversed()

    let origin = (frame, start.map { peers[$0].id } ?? focus.id, local)
    let plan = FocusPlan(candidates: ranked, direction: direction, origin: origin)
    return cycleAtEdge(plan, focus: focus, local: local, wrap: wrap, saved: history?.cycle)
}

// A dead end turns the directional ranking into one repeatable lap, including hidden windows.
private func cycleAtEdge(_ plan: FocusPlan, focus: Window, local: [Window], wrap: ArraySlice<Window>, saved: [CGWindowID]?) -> FocusPlan {
    let direction = plan.direction
    let frame = focus.frame
    let ranked = plan.candidates
    func end(_ w: Window) -> CGFloat { direction.farEdgePosition(of: w.frame) }
    let outer =
        local.filter { contains($0.frame, frame) }.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height } ?? focus
    let roots = local.filter { Overlap(outer.frame, $0.frame).sameStack }
    let members = local.filter { w in roots.contains { $0.id == w.id || contains($0.frame, w.frame) } }
    guard members.count > 1 else { return plan }
    let ids = Set(members.map(\.id))
    // Leave the cycle as soon as there is a way out in this direction.
    let outside = ranked.filter { !ids.contains($0.id) }
    guard outside.allSatisfy({ outer.frame.intersects($0.frame) && end($0) <= end(outer) }) else { return plan }
    if let order = saved, Set(order) == ids, let i = order.firstIndex(of: focus.id) {
        let next = (order[(i + 1)...] + order[..<i]).compactMap { id in members.first { $0.id == id } }
        return FocusPlan(candidates: next + outside, direction: direction, cycle: order)
    }
    if let first = ranked.first, !ids.contains(first.id) { return plan }
    var next = ranked.filter { ids.contains($0.id) }
    if next.count + 1 < members.count {
        let known = Set(next.map(\.id))
        let missing = members.filter { $0.id != focus.id && !known.contains($0.id) }
        let insert = next.indices.first { i in wrap.contains { $0.id == next[i].id } || (i > 0 && contains(next[i].frame, frame)) }
        next.insert(contentsOf: missing, at: insert ?? next.count)
    }
    return FocusPlan(candidates: next + outside, direction: direction, cycle: [focus.id] + next.map(\.id))
}
