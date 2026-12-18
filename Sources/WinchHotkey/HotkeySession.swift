import Foundation

// Only login agents wait. Checks and foreground runs must return errors to the caller.
struct HotkeySession {
    let marker: String?
    var pause: () throws -> Void = { Thread.sleep(forTimeInterval: 1) }
    var request: (HotkeyPermission) -> Void = { $0.request() }
    var granted: (HotkeyPermission) -> Bool = { $0.granted }
    var report: (String) -> Void = { FileHandle.standardError.write(Data("winch-hotkey: \($0)\n".utf8)) }

    func run(snapshot: () -> HotkeyConfiguration.Snapshot, listen: (HotkeyConfiguration) throws -> Void) throws {
        var requested = Set<HotkeyPermission>()
        while true {
            let input = snapshot()
            let config: HotkeyConfiguration
            do {
                config = try input.validated()
                guard !config.bindings.isEmpty else {
                    throw HotkeyError("\(config.file.path): Add at least one key binding before starting the listener.")
                }
            } catch {
                guard let marker else { throw error }
                wait(.waitingForConfig, at: marker, error: error)
                repeat { try pause() } while snapshot() == input
                continue
            }
            do {
                try listen(config)
                return
            } catch let permission as HotkeyPermission {
                if let marker { wait(.waitingForPermission, at: marker, error: permission) }
                if requested.insert(permission).inserted { request(permission) }
                guard marker != nil else { throw permission }
                while !granted(permission) { try pause() }
                // Re-read bindings that may have changed while access was disabled.
            }
        }
    }

    private func wait(_ status: HotkeyAgent.Status, at path: String, error: Error) {
        try? "\(getpid()) \(status.rawValue)".write(toFile: path, atomically: true, encoding: .utf8)
        report("\(error.localizedDescription) \(status.rawValue)")
    }
}
