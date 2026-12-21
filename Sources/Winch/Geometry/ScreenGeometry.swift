import CoreGraphics

package enum Direction: String, Codable {
    case left, right, up, down

    package func edgePosition(of frame: CGRect) -> CGFloat {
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

    package func centerPosition(of frame: CGRect) -> CGFloat {
        (edgePosition(of: frame) + farEdgePosition(of: frame)) / 2
    }

    package func farEdgePosition(of frame: CGRect) -> CGFloat {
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

package func displayIndex(for frame: CGRect, in displays: [CGRect]) -> Int? {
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

// Keep Core Graphics' front-to-back order within each group.
package func frontmostCandidates(in windows: [Window], from sourceFrame: CGRect, displays: [CGRect]) -> [Window] {
    guard let display = displayIndex(for: sourceFrame, in: displays) else { return windows }

    var preferred: [Window] = []
    var other: [Window] = []
    for window in windows {
        if displayIndex(for: window.frame, in: displays) == display {
            preferred.append(window)
        } else {
            other.append(window)
        }
    }
    return preferred + other
}

// Accessibility may round a requested frame to whole screen points.
private let frameRoundingTolerance: CGFloat = 1

package func framesMatch(_ first: CGRect, _ second: CGRect) -> Bool {
    abs(first.minX - second.minX) <= frameRoundingTolerance && abs(first.maxX - second.maxX) <= frameRoundingTolerance
        && abs(first.minY - second.minY) <= frameRoundingTolerance && abs(first.maxY - second.maxY) <= frameRoundingTolerance
}

// Prefer displays straight ahead, then the closest edge and the window's row or column.
package func adjacentDisplay(to frame: CGRect, toward direction: Direction, in displays: [CGRect]) -> Int? {
    guard let index = displayIndex(for: frame, in: displays) else { return nil }
    let source = displays[index]
    let axis: Direction = direction == .left || direction == .right ? .down : .right
    let center = axis.centerPosition(of: frame)
    func rank(_ display: CGRect) -> (Int, CGFloat, CGFloat, CGFloat) {
        let start = axis.edgePosition(of: display)
        let end = axis.farEdgePosition(of: display)
        let overlaps = start < axis.farEdgePosition(of: source) && end > axis.edgePosition(of: source)
        return (
            overlaps ? 0 : 1, direction.edgePosition(of: display), max(0, start - center, center - end),
            abs(axis.centerPosition(of: display) - center)
        )
    }
    return displays.indices.filter {
        direction.edgePosition(of: displays[$0]) >= direction.farEdgePosition(of: source)
    }.min { rank(displays[$0]) < rank(displays[$1]) }
}

package func scaledFrame(_ frame: CGRect, from source: CGRect, to target: CGRect) -> CGRect {
    // Scale edges independently so adjacent snapped windows share a rounded boundary.
    func x(_ value: CGFloat) -> CGFloat { target.minX + ((value - source.minX) * target.width / source.width).rounded() }
    func y(_ value: CGFloat) -> CGFloat { target.minY + ((value - source.minY) * target.height / source.height).rounded() }
    let left = x(frame.minX)
    let top = y(frame.minY)
    return CGRect(x: left, y: top, width: max(1, x(frame.maxX) - left), height: max(1, y(frame.maxY) - top))
}
