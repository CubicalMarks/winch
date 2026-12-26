import Foundation

extension Desktop {
    // Use a separate session record so aliases never displace undo history.
    package static func withAliases(
        _ change: (inout [String: WindowIdentity]) throws(WinchError) -> Void
    ) throws(WinchError) {
        try withWindowLock { () throws(WinchError) in
            let record: SharedSessionRecord
            let saved: [String: WindowIdentity]
            do {
                record = try SharedSessionRecord(name: LoginSharedMemory.name(prefix: "winchalias1"))
                saved = try record.load([String: WindowIdentity].self) ?? [:]
            } catch {
                throw WinchError("Could not read window aliases.")
            }
            var aliases = saved
            try change(&aliases)
            if aliases != saved {
                do { try record.save(aliases) } catch { throw WinchError("Could not save window aliases.") }
            }
        }
    }
}
