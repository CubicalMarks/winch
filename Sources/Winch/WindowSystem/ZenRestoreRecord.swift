import CoreGraphics
import Foundation

enum ZenChange: Codable, Equatable {
    case hideApplication(pid: pid_t, launchedAt: Date)
    case minimizeWindow(WindowIdentity)
}

enum ZenChangeResult {
    case changed
    case unavailable
    case failed
}

struct ZenRestoreRecord: Codable, Equatable {
    struct Entry: Codable, Equatable {
        let change: ZenChange
        var pendingThrough: Date? = nil
    }

    private static let visibilitySettlingInterval: TimeInterval = 2
    private(set) var entries: [Entry] = []

    mutating func enter(
        _ changes: [ZenChange], apply: (ZenChange) -> ZenChangeResult,
        checkpoint: (ZenRestoreRecord) throws(WinchError) -> Void
    ) throws(WinchError) {
        var failures = 0
        for change in changes {
            // Journal the request before changing visibility so an interrupted command can restore it.
            entries.append(Entry(change: change, pendingThrough: Date().addingTimeInterval(Self.visibilitySettlingInterval)))
            try checkpoint(self)
            switch apply(change) {
            case .changed:
                entries[entries.count - 1].pendingThrough = nil
            case .unavailable:
                entries.removeLast()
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
        for index in entries.indices.reversed() {
            if case .failed = restore(entries[index]) { continue }
            entries.remove(at: index)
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
