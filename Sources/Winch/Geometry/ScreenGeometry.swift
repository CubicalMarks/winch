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

// Accessibility may round a requested frame to whole screen points.
private let frameRoundingTolerance: CGFloat = 1

package func framesMatch(_ first: CGRect, _ second: CGRect) -> Bool {
    abs(first.minX - second.minX) <= frameRoundingTolerance && abs(first.maxX - second.maxX) <= frameRoundingTolerance
        && abs(first.minY - second.minY) <= frameRoundingTolerance && abs(first.maxY - second.maxY) <= frameRoundingTolerance
}
