import Foundation

// Only login agents wait. Checks and foreground runs must return errors to the caller.
struct HotkeySession {
    let marker: String?
    var validator = HotkeyConfiguration.shell
    var pause: () throws -> Void = { Thread.sleep(forTimeInterval: 1) }
    var request: (HotkeyPermission) -> Void = { $0.request() }
    var granted: (HotkeyPermission) -> Bool = { $0.granted }
    var report: (String) -> Void = reportHotkeyError

    func run(snapshot: () -> HotkeyConfiguration.Snapshot, listen: (HotkeyConfiguration) throws -> Void) throws {
        var requested = Set<HotkeyPermission>()
        var retryingValidator = false
        while true {
            let input = snapshot()
            let config: HotkeyConfiguration
            do {
                config = try input.validated(using: validator)
                retryingValidator = false
                guard !config.bindings.isEmpty else {
                    throw HotkeyError("\(config.file.path): Add at least one key binding before starting the listener.")
                }
            } catch let error as ShellValidatorUnavailable {
                guard let marker else { throw error }
                if !retryingValidator { wait(.waitingForValidator, at: marker, error: error) }
                retryingValidator = true
                // A failed shell launch says nothing about the bindings. Retry even without edits.
                let pollsBeforeValidatorRetry = 10
                for _ in 0..<pollsBeforeValidatorRetry {
                    try pause()
                    if snapshot() != input { break }
                }
                continue
            } catch {
                guard let marker else { throw error }
                retryingValidator = false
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
