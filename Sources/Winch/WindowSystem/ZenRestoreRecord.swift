import CoreGraphics
import Foundation

enum ZenChange: Codable, Hashable {
    case hideApplication(pid: pid_t, launchedAt: Date)
    case minimizeWindow(WindowIdentity)
}

enum ZenChangeResult {
    case changed
    case unavailable
    case failed
}

struct ZenWindowOrder: Codable, Equatable {
    private static let maximumRestorePasses = 3

    let frontToBack: [WindowIdentity]

    func windowsToRaise(current: [WindowIdentity], keepingFocusOn focused: WindowIdentity?) -> [WindowIdentity] {
        let visible = Set(current)
        var desired = frontToBack.filter { visible.contains($0) }
        if let focused, let index = desired.firstIndex(of: focused) {
            desired.remove(at: index)
            desired.insert(focused, at: 0)
        }

        // Raises move to the front. Keep the longest back portion already in order.
        var suffix = desired.endIndex
        for window in current.reversed() where suffix > desired.startIndex {
            if window == desired[suffix - 1] { suffix -= 1 }
        }
        return Array(desired[..<suffix].reversed())
    }

    @discardableResult
    func restore(
        from initial: [WindowIdentity], keepingFocusOn focused: WindowIdentity?,
        withinBudget: () -> Bool, raise: (WindowIdentity) -> Void, observe: ([WindowIdentity]) -> [WindowIdentity]
    ) -> Bool {
        var current = initial
        var attemptedOrders: Set<[WindowIdentity]> = []
        var raised = false
        for _ in 0..<Self.maximumRestorePasses {
            guard withinBudget(), attemptedOrders.insert(current).inserted else { break }
            let corrections = windowsToRaise(current: current, keepingFocusOn: focused)
            guard !corrections.isEmpty else { break }
            for window in corrections {
                guard withinBudget() else { return raised }
                raise(window)
                raised = true
            }
            if !withinBudget() { break }
            current = observe(current)
        }
        return raised
    }

}

struct ZenRestoreRecord: Codable, Equatable {
    struct Entry: Codable, Equatable {
        let change: ZenChange
        var pendingThrough: Date? = nil
    }

    private static let visibilitySettlingInterval: TimeInterval = 2
    private(set) var entries: [Entry] = []
    private(set) var windowOrder: ZenWindowOrder?

    mutating func enter(
        _ changes: [ZenChange], windowOrder: ZenWindowOrder? = nil, apply: (ZenChange) -> ZenChangeResult,
        checkpoint: (ZenRestoreRecord) throws(WinchError) -> Void
    ) throws(WinchError) {
        var failures = 0
        for change in changes {
            // Journal the request before changing visibility so an interrupted command can restore it.
            self.windowOrder = windowOrder
            entries.append(Entry(change: change, pendingThrough: Date().addingTimeInterval(Self.visibilitySettlingInterval)))
            try checkpoint(self)
            switch apply(change) {
            case .changed:
                entries[entries.count - 1].pendingThrough = nil
            case .unavailable:
                entries.removeLast()
                if entries.isEmpty { self.windowOrder = nil }
            case .failed:
                failures += 1
                continue
            }
            try checkpoint(self)
        }
        if failures > 0 { throw WinchError("Zen could not confirm \(failures) visibility change(s). Run winch zen to restore.") }
    }

    mutating func leave(
        restore: (Entry) -> ZenChangeResult, checkpoint: (ZenRestoreRecord) throws(WinchError) -> Void
    ) throws(WinchError) {
        if let windowOrder {
            // Unhide brings an app's windows back as a group. Restore the deepest group
            // first so interleaved stacks need fewer raises. The loop below runs in reverse.
            func depth(_ entry: Entry) -> Int {
                guard case .hideApplication(let pid, _) = entry.change else { return .max }
                return windowOrder.frontToBack.lastIndex { $0.pid == pid } ?? windowOrder.frontToBack.endIndex
            }
            entries.sort { depth($0) < depth($1) }
        }
        for index in entries.indices.reversed() {
            if case .failed = restore(entries[index]) { continue }
            entries.remove(at: index)
            if entries.isEmpty { windowOrder = nil }
            try checkpoint(self)
        }
        if !entries.isEmpty {
            throw WinchError("Zen could not restore \(entries.count) item(s). Run winch zen to retry.")
        }
    }

    static func load(from storage: SharedSessionRecord, legacy: () throws -> SharedSessionRecord) throws -> Self {
        if let record = try storage.load(Self.self) { return record }

        // Import a session started by an earlier experimental build only once.
        struct LegacyHistory: Decodable {
            let zenChanges: [ZenChange]?
        }
        let changes = (try? legacy().load(LegacyHistory.self))?.zenChanges ?? []
        let record = Self(entries: changes.map { Entry(change: $0) })
        try storage.save(record)
        return record
    }

    static func waitForPendingChange(through deadline: Date?, observed: () -> Bool) -> Bool {
        if observed() { return true }
        guard let deadline else { return false }
        let remaining = min(deadline.timeIntervalSinceNow, visibilitySettlingInterval)
        guard remaining > 0 else { return false }
        return confirmAccessibilityChange(timeout: .seconds(remaining), processEvents: true, observed)
    }
}
