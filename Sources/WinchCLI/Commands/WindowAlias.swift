import Winch

enum WindowAlias {
    static func valid(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix("-") && name.allSatisfy { $0.isLetter || $0.isNumber || "._-".contains($0) }
    }

    @MainActor
    static func remove(_ name: String) throws(WinchError) {
        try Desktop.withAliases { (aliases) throws(WinchError) in
            guard aliases.removeValue(forKey: name) != nil else { throw WinchError("Unknown window alias: \(name)") }
        }
    }

    @MainActor
    static func target(_ name: String, in desktop: Desktop) throws(WinchError) -> (identity: WindowIdentity, desktop: Desktop) {
        var window: WindowIdentity?
        try Desktop.withAliases { window = $0[name] }
        guard let window else { throw WinchError("Unknown window alias: \(name)") }
        do {
            return (window, try desktop.targeting(window))
        } catch .windowGone {
            try Desktop.withAliases { discard([window], from: &$0) }
            throw WinchError("Window for alias \(name) is gone.")
        }
    }

    // Remove all names for a gone window, preserving concurrent reassignments.
    static func discard(_ stale: Set<WindowIdentity>, from aliases: inout [String: WindowIdentity]) {
        aliases = aliases.filter { !stale.contains($0.value) }
    }

    @MainActor
    static func list() throws(WinchError) {
        var aliases: [String: WindowIdentity] = [:]
        try Desktop.withAliases { aliases = $0 }
        guard !aliases.isEmpty else { return }
        let desktop = try Desktop.current()
        let windows = desktop.windowInfo(ids: Set(aliases.values.map(\.id)))
        let rows = Dictionary(uniqueKeysWithValues: windows.map { ($0.id, $0) })
        var stale = Set<WindowIdentity>()
        var listed: [WindowIdentity: String] = [:]
        for identity in Set(aliases.values) {
            do {
                guard let row = rows[identity.id] else {
                    // Discovery can miss a live window. Confirm before discarding it.
                    _ = try desktop.targeting(identity)
                    continue
                }
                guard row.pid == identity.pid else { throw WinchError.windowGone }
                _ = try identity.owner()
                listed[identity] = WindowQuery.tsv(row)
            } catch WinchError.windowGone {
                stale.insert(identity)
            } catch {
                continue
            }
        }
        if !stale.isEmpty { try Desktop.withAliases { discard(stale, from: &$0) } }
        for name in aliases.keys.sorted() {
            if let identity = aliases[name], let row = listed[identity] { print("\(name)\t\(row)") }
        }
    }
}
