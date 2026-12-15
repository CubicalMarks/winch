import CoreGraphics
import Foundation

struct WindowIdentity: Codable, Equatable {
    let pid: pid_t
    let id: CGWindowID
    let launchedAt: Date
}

struct WindowHistory: Codable, Equatable {
    private struct FrameChange: Codable, Equatable {
        let window: WindowIdentity
        let frame: CGRect
    }

    private static let frameLimit = 50
    private var frameChanges: [FrameChange] = []
    var previousFocus: WindowIdentity?

    mutating func recordFrame(_ frame: CGRect, for window: WindowIdentity) {
        frameChanges.append(FrameChange(window: window, frame: frame))
        if frameChanges.count > Self.frameLimit {
            frameChanges.removeFirst(frameChanges.count - Self.frameLimit)
        }
    }

    func previousFrame(for window: WindowIdentity) -> CGRect? {
        frameChanges.last { $0.window == window }?.frame
    }

    mutating func discardPreviousFrame(for window: WindowIdentity) {
        if let index = frameChanges.lastIndex(where: { $0.window == window }) {
            frameChanges.remove(at: index)
        }
    }
}
