import Foundation

extension Desktop {
    // Use a separate session record so aliases never displace undo history.
    @discardableResult
    package static func withAliases(
        _ change: (inout [String: WindowIdentity]) throws(WinchError) -> Void
    ) throws(WinchError) -> [String: WindowIdentity] {
        var aliases: [String: WindowIdentity] = [:]
        try withWindowLock { () throws(WinchError) in
            let record: SharedSessionRecord
            let saved: [String: WindowIdentity]
            do {
                record = try SharedSessionRecord(name: LoginSharedMemory.name(prefix: "winchalias1"))
                saved = try record.load([String: WindowIdentity].self) ?? [:]
            } catch {
                throw WinchError("Could not read window aliases.")
            }
            aliases = saved
            try change(&aliases)
            if aliases != saved {
                do { try record.save(aliases) } catch { throw WinchError("Could not save window aliases.") }
            }
        }
        return aliases
    }

    package static func aliases() throws(WinchError) -> [String: WindowIdentity] {
        try withAliases { _ in }
    }

    static func validateAliasTarget(_ identity: WindowIdentity) throws(WinchError) {
        let budget = AccessibilityReadBudget(duration: .milliseconds(100))
        guard let desktop = Desktop(budget: budget) else { throw .windowGone }
        _ = try desktop.targeting(identity, budget: budget)
    }
}

package struct AliasEdit {
    let target: WindowIdentity
    private var confirmation: (name: String, owner: WindowIdentity)?

    init(target: WindowIdentity) { self.target = target }

    mutating func resetConfirmation() { confirmation = nil }

    package static func valid(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix("-") && name.allSatisfy { $0.isLetter || $0.isNumber || "._-".contains($0) }
    }

    mutating func assign(_ name: String, in aliases: inout [String: WindowIdentity]) throws(WinchError) -> Bool {
        guard Self.valid(name) else { throw WinchError("Use letters, numbers, dots, underscores or hyphens. No leading hyphen.") }
        if let owner = aliases[name], owner != target, confirmation?.name != name || confirmation?.owner != owner {
            confirmation = (name, owner)
            return false
        }
        aliases[name] = target
        return true
    }

    func remove(_ name: String, in aliases: inout [String: WindowIdentity]) throws(WinchError) {
        guard aliases[name] == target else { throw WinchError("Alias changed. Reopen the editor.") }
        aliases[name] = nil
    }
}
