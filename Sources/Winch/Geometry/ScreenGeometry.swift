import CoreGraphics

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

func displayIndex(for frame: CGRect, in displays: [CGRect]) -> Int? {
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
