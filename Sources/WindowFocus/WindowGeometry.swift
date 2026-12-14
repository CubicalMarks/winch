import CoreGraphics

struct Window {
    let pid: pid_t
    let frame: CGRect
    let id: CGWindowID
}

enum Direction: String {
    case left, right, up, down

    func edgePosition(of frame: CGRect) -> CGFloat {
        switch self {
        case .left:
            -frame.maxX
        case .right:
            frame.minX
        case .up:
            -frame.maxY
        case .down:
            frame.minY
        }
    }

    func farEdgePosition(of frame: CGRect) -> CGFloat {
        switch self {
        case .left:
            -frame.minX
        case .right:
            frame.maxX
        case .up:
            -frame.minY
        case .down:
            frame.maxY
        }
    }
}

private func sameGeometry(_ a: CGRect, _ b: CGRect) -> Bool {
    let intersection = a.intersection(b)
    guard !intersection.isNull else { return false }

    let overlap = intersection.width * intersection.height
    let largerArea = max(a.width * a.height, b.width * b.height)
    return overlap / largerArea >= 0.90
}

private func displayIndex(for frame: CGRect, in displays: [CGRect]) -> Int? {
    if frame.isEmpty {
        return displays.firstIndex { $0.contains(frame.origin) }
    }

    var largestArea: CGFloat = 0
    var bestIndex: Int?
    for (index, display) in displays.enumerated() {
        let overlap = display.intersection(frame)
        let area = overlap.width * overlap.height
        if area > largestArea {
            largestArea = area
            bestIndex = index
        }
    }
    return bestIndex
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
    displays: [CGRect] = []
) -> [Window] {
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
        let isStacked = { (window: Window) in sameGeometry(focusedFrame, window.frame) }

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
            let isInNearestStack = { (window: Window) in sameGeometry(nearest.frame, window.frame) }
            // Enter the enclosing stack in its usual edge order.
            enclosingByDistance = enclosing.filter(isInNearestStack)
                + enclosingByDistance.filter { !isInNearestStack($0) }
        }

        var directional = ahead.filter { !isStacked($0) }
        if direction == .left || direction == .right {
            let bySharedRow = Dictionary(grouping: directional) { window in
                let frame = window.frame
                let overlap = min(focusedFrame.maxY, frame.maxY) - max(focusedFrame.minY, frame.minY)
                return overlap >= min(focusedFrame.height, frame.height) / 2
            }
            directional = (bySharedRow[true] ?? []) + (bySharedRow[false] ?? [])
        }
        let stackInsertion = directional.firstIndex { focusedFrame.contains($0.frame) }
            ?? directional.endIndex

        return Array(directional[..<stackInsertion])
            + ahead.filter(isStacked)
            + directional[stackInsertion...]
            + across
            + enclosingByDistance
            + behind.filter(isStacked)
    }

    let sourceEdge = direction.edgePosition(of: sourceFrame)
    let start = local.firstIndex { direction.edgePosition(of: $0.frame) >= sourceEdge }
        ?? local.endIndex
    return Array(local[start...]) + across
}
