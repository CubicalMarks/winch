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
    struct FrameChange: Codable, Equatable {
        let window: WindowIdentity
        let frame: CGRect
        let desktopID: UInt64?
        let display: String?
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
    package var previewAccessRequestPID: pid_t?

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

    package mutating func recordFrame(_ frame: CGRect, desktopID: UInt64? = nil, display: String? = nil, for window: WindowIdentity) {
        clearSnapCycle(for: window)
        frameChanges.append(FrameChange(window: window, frame: frame, desktopID: desktopID, display: display))
        if frameChanges.count > Self.frameLimit {
            frameChanges.removeFirst(frameChanges.count - Self.frameLimit)
        }
    }

    enum RestoreOutcome {
        case applied
        case obsolete
    }

    // Only a definitive outcome consumes an entry. A thrown error leaves it at the top.
    mutating func undo(for window: WindowIdentity, restore: (FrameChange) throws(WinchError) -> RestoreOutcome) throws(WinchError) -> Int {
        var skipped = 0
        while let index = frameChanges.lastIndex(where: { $0.window == window }) {
            let outcome = try restore(frameChanges[index])
            frameChanges.remove(at: index)
            clearSnapCycle(for: window)
            switch outcome {
            case .applied: return skipped
            case .obsolete: skipped += 1
            }
        }
        if skipped > 0 { throw WinchError("Skipped obsolete changes. No more changes to undo for the focused window.") }
        throw WinchError("No Winch changes to undo for the focused window.")
    }

    func previousChange(for window: WindowIdentity) -> FrameChange? {
        frameChanges.last { $0.window == window }
    }

    package mutating func clearSnapCycle(for window: WindowIdentity) {
        if lastSnapCycle?.window == window { lastSnapCycle = nil }
    }
}

extension WindowHistory {
    // A session can outlive a build. Keep each field and list entry we can read.
    private struct Entry<Value: Decodable>: Decodable {
        let value: Value?

        init(from decoder: Decoder) throws {
            value = try? Value(from: decoder)
        }
    }

    package init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        frameChanges = (try? values.decode([Entry<FrameChange>].self, forKey: .frameChanges))?.compactMap(\.value) ?? []
        recentFocus = (try? values.decode([Entry<WindowIdentity>].self, forKey: .recentFocus))?.compactMap(\.value)
        previousFocus = try? values.decode(WindowIdentity.self, forKey: .previousFocus)
        focusStackTraversal = try? values.decode(FocusStackTraversal.self, forKey: .focusStackTraversal)
        lastSnapCycle = try? values.decode(SnapCycleProgress.self, forKey: .lastSnapCycle)
        previewAccessRequestPID = try? values.decode(pid_t.self, forKey: .previewAccessRequestPID)
    }
}
