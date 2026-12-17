import CoreGraphics
import Foundation

package struct WindowIdentity: Codable, Hashable {
    package let pid: pid_t
    package let id: CGWindowID
    package let launchedAt: Date

    package init(pid: pid_t, id: CGWindowID, launchedAt: Date) {
        self.pid = pid
        self.id = id
        self.launchedAt = launchedAt
    }
}

package struct WindowHistory: Codable, Equatable {
    private struct FrameChange: Codable, Equatable {
        let window: WindowIdentity
        let frame: CGRect
    }

    package struct FocusStackTraversal: Codable, Equatable {
        package let direction: Direction
        package let entryID: CGWindowID
        package let focusedID: CGWindowID
        package let nestedFromPeerID: CGWindowID?
        package let visitedNestedIDs: Set<CGWindowID>?

        package init(
            direction: Direction, entryID: CGWindowID, focusedID: CGWindowID,
            nestedFromPeerID: CGWindowID? = nil, visitedNestedIDs: Set<CGWindowID>? = nil
        ) {
            self.direction = direction
            self.entryID = entryID
            self.focusedID = focusedID
            self.nestedFromPeerID = nestedFromPeerID
            self.visitedNestedIDs = visitedNestedIDs
        }
    }

    private static let frameLimit = 50
    private static let recentFocusLimit = 32
    private var frameChanges: [FrameChange] = []
    // Optional so existing login-session history still decodes.
    private var recentFocus: [WindowIdentity]?
    package var previousFocus: WindowIdentity?
    package var focusStackTraversal: FocusStackTraversal?
    package var lastSnapCycle: SnapCycleProgress?
    package var requestedPreviewAccess: Bool?
    var zenChanges: [ZenChange]?

    package var recentWindows: [WindowIdentity] { recentFocus ?? [] }

    package mutating func recordFocus(from source: WindowIdentity?, to destination: WindowIdentity) {
        guard source != destination else { return }
        previousFocus = source
        recordRecentFocus(from: source, to: destination)
    }

    package mutating func recordSwitcherFocus(from source: WindowIdentity?, to destination: WindowIdentity) {
        guard source != destination else { return }
        recordRecentFocus(from: source, to: destination)
        focusStackTraversal = nil
    }

    private mutating func recordRecentFocus(from source: WindowIdentity?, to destination: WindowIdentity) {
        var observed = [destination]
        if let source { observed.append(source) }
        let older = recentWindows.filter { !observed.contains($0) }
        recentFocus = Array((observed + older).prefix(Self.recentFocusLimit))
    }

    package mutating func recordFrame(_ frame: CGRect, for window: WindowIdentity) {
        clearSnapCycle(for: window)
        frameChanges.append(FrameChange(window: window, frame: frame))
        if frameChanges.count > Self.frameLimit {
            frameChanges.removeFirst(frameChanges.count - Self.frameLimit)
        }
    }

    package func previousFrame(for window: WindowIdentity) -> CGRect? {
        frameChanges.last { $0.window == window }?.frame
    }

    package mutating func clearSnapCycle(for window: WindowIdentity) {
        if lastSnapCycle?.window == window { lastSnapCycle = nil }
    }

    package mutating func discardPreviousFrame(for window: WindowIdentity) {
        clearSnapCycle(for: window)
        if let index = frameChanges.lastIndex(where: { $0.window == window }) {
            frameChanges.remove(at: index)
        }
    }
}
