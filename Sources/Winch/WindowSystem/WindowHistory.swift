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
        var swapID: Int?
        var applied: CGRect?
    }

    package struct FocusStackTraversal: Codable, Equatable {
        package let direction: Direction
        package let entryID: CGWindowID
        package let focusedID: CGWindowID
        package let cycle: [CGWindowID]?

        package init(
            direction: Direction, entryID: CGWindowID, focusedID: CGWindowID,
            cycle: [CGWindowID]? = nil
        ) {
            self.direction = direction
            self.entryID = entryID
            self.focusedID = focusedID
            self.cycle = cycle
        }
    }

    private static let frameLimit = 50
    private static let recentFocusLimit = 32
    private var frameChanges: [FrameChange] = []
    private var recentFocus: [WindowIdentity] = []
    package var focusStackTraversal: FocusStackTraversal?
    private(set) var snapCycles: [SnapCycleProgress] = []
    package var previewAccessRequestPID: pid_t?

    package var recentWindows: [WindowIdentity] { recentFocus }

    package mutating func focusLast(
        from source: WindowIdentity?, visible: [Window]? = nil, focus: (WindowIdentity) throws(WinchError) -> Void
    ) -> WinchError? {
        for target in recentFocus where target != source {
            if let visible, !target.isVisible(in: visible) { continue }
            do {
                try focus(target)
                recordFocus(from: source, to: target)
                return nil
            } catch .windowNotShown {
                continue
            } catch .windowGone {
                recentFocus.removeAll { $0 == target }
            } catch {
                return error
            }
        }
        return .noPreviousWindow
    }

    mutating func observeFocus(_ window: WindowIdentity) {
        // Winch may already have recorded this move and started a directional cycle.
        guard recentFocus.first != window else { return }
        recordFocus(from: nil, to: window)
    }

    package mutating func recordFocus(from source: WindowIdentity?, to destination: WindowIdentity?) {
        guard source != destination else { return }
        focusStackTraversal = nil
        let observed = [destination, source].compactMap { $0 }
        let older = recentFocus.filter { !observed.contains($0) }
        recentFocus = Array((observed + older).prefix(Self.recentFocusLimit))
    }

    package mutating func recordFrame(_ frame: CGRect, desktopID: UInt64? = nil, for window: WindowIdentity) {
        clearSnapCycle(for: window)
        append(FrameChange(window: window, frame: frame, desktopID: desktopID))
    }

    mutating func recordSwap(
        _ first: WindowIdentity, from a: CGRect, to appliedA: CGRect,
        _ second: WindowIdentity, from b: CGRect, to appliedB: CGRect
    ) {
        guard a != appliedA || b != appliedB else { return }
        focusStackTraversal = nil
        // A fixed-size window may already be at its destination.
        if a == appliedA { return recordFrame(b, for: second) }
        if b == appliedB { return recordFrame(a, for: first) }
        let id = (frameChanges.compactMap(\.swapID).max() ?? 0) &+ 1
        clearSnapCycle(for: first)
        clearSnapCycle(for: second)
        append(FrameChange(window: first, frame: a, desktopID: nil, swapID: id, applied: appliedA))
        append(FrameChange(window: second, frame: b, desktopID: nil, swapID: id, applied: appliedB))
    }

    // The requested half has already been popped. Never reach past a newer change.
    func partner(of change: FrameChange) -> FrameChange? {
        guard let id = change.swapID, let partner = frameChanges.last(where: { $0.swapID == id }),
            frameChanges.last(where: { $0.window == partner.window }) == partner
        else { return nil }
        return partner
    }

    private mutating func append(_ change: FrameChange) {
        frameChanges.append(change)
        if frameChanges.count > Self.frameLimit {
            frameChanges.removeFirst(frameChanges.count - Self.frameLimit)
        }
    }

    mutating func popChange(for window: WindowIdentity) -> FrameChange? {
        guard let index = frameChanges.lastIndex(where: { $0.window == window }) else { return nil }
        clearSnapCycle(for: window)
        return frameChanges.remove(at: index)
    }

    mutating func clearUndo(for window: WindowIdentity) {
        frameChanges.removeAll { $0.window == window }
        clearSnapCycle(for: window)
    }

    package func snapCycle(for window: WindowIdentity) -> SnapCycleProgress? {
        snapCycles.last { $0.window == window }
    }

    package func recentSnap(_ side: SnapSettings.Placement, on desktopID: UInt64, in bounds: CGRect, now: Date = Date())
        -> SnapCycleProgress?
    {
        guard let last = snapCycles.last(where: { $0.command.placement == side && $0.desktopID == desktopID && $0.bounds == bounds }),
            let time = last.snappedAt, (0..<180).contains(now.timeIntervalSince(time))
        else { return nil }
        return last
    }

    package mutating func recordSnapCycle(_ progress: SnapCycleProgress, from original: CGRect? = nil) {
        if let original, original != progress.applied {
            append(FrameChange(window: progress.window, frame: original, desktopID: nil))
        }
        // Only the latest entry for a window drives cycling. Keep its other sides for smart snaps.
        snapCycles.removeAll { $0.window == progress.window && $0.command.placement == progress.command.placement }
        snapCycles.append(progress)
        if snapCycles.count > Self.frameLimit { snapCycles.removeFirst() }
    }

    package mutating func clearSnapCycle(for window: WindowIdentity) {
        snapCycles.removeAll { $0.window == window }
    }

    mutating func discardOlderCycles() {
        snapCycles.removeFirst((snapCycles.count + 1) / 2)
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

    private enum LegacyKey: String, CodingKey { case previousFocus }

    package init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        frameChanges = (try? values.decode([Entry<FrameChange>].self, forKey: .frameChanges))?.compactMap(\.value) ?? []
        if let entries = try? values.decode([Entry<WindowIdentity>].self, forKey: .recentFocus) {
            recentFocus = entries.compactMap(\.value)
        } else if let previous = try? decoder.container(keyedBy: LegacyKey.self).decode(WindowIdentity.self, forKey: .previousFocus) {
            recentFocus = [previous]
        }
        focusStackTraversal = try? values.decode(FocusStackTraversal.self, forKey: .focusStackTraversal)
        snapCycles = (try? values.decode([Entry<SnapCycleProgress>].self, forKey: .snapCycles))?.compactMap(\.value) ?? []
        previewAccessRequestPID = try? values.decode(pid_t.self, forKey: .previewAccessRequestPID)
    }
}
