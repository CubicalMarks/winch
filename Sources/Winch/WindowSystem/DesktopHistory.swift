// Accessed under the Space transition lock. Keep this independent of window
// history so switching an empty desktop never needs the window geometry lock.
struct DesktopHistory {
    let store: SharedSessionRecord

    static func open() -> DesktopHistory? {
        guard let store = try? SharedSessionRecord(name: LoginSharedMemory.name(prefix: "winchsp1")) else { return nil }
        return DesktopHistory(store: store)
    }

    func load() -> [String: UInt64] {
        (try? store.load([String: UInt64].self)) ?? [:]
    }

    func record(_ source: UInt64, on display: String) {
        var previous = load()
        previous[display] = source
        // A confirmed switch should still succeed if session history is unavailable.
        try? store.save(previous)
    }
}
