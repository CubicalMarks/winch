import CoreGraphics

enum SnapCommand: String {
    static let usage = "winch snap left|right|topLeft|topRight|bottomLeft|bottomRight|fill"

    case left, right, topLeft, topRight, bottomLeft, bottomRight, fill

    init?(arguments: ArraySlice<String>) {
        guard arguments.count == 1, let value = arguments.first else { return nil }
        self.init(rawValue: value)
    }

    func frame(in bounds: CGRect) -> CGRect {
        if self == .fill { return bounds }

        let splitX = bounds.minX + (bounds.width / 2).rounded(.down)
        let splitY = bounds.minY + (bounds.height / 2).rounded(.down)
        let (minX, maxX) = switch self {
        case .left, .topLeft, .bottomLeft: (bounds.minX, splitX)
        default: (splitX, bounds.maxX)
        }
        let (minY, maxY) = switch self {
        case .topLeft, .topRight: (bounds.minY, splitY)
        case .bottomLeft, .bottomRight: (splitY, bounds.maxY)
        default: (bounds.minY, bounds.maxY)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    @MainActor
    func run(in desktop: Desktop) throws(WinchError) {
        try desktop.updateFocusedWindow(
            missingWindow: "No focused window to snap."
        ) { (window, original, bounds) throws(WinchError) -> Bool in
            guard let bounds else { throw WinchError("Could not find a display for the focused window.") }
            let target = frame(in: bounds)
            if target == original { return false }

            guard desktop.applyFrame(target, from: original, to: window) else {
                throw WinchError("The focused window could not be snapped.")
            }
            return true
        }
    }
}
