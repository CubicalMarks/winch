import AppKit
import CoreGraphics

private let zenApplicationVisibilityTimeout: Duration = .milliseconds(300)
private let zenWindowRestoreTimeout: Duration = .milliseconds(250)
private let zenFocusRestoreTimeout: Duration = .milliseconds(350)

func setZenApplicationHidden(
    _ hidden: Bool, pendingHideThrough: Date? = nil,
    isHidden: () -> Bool, isTerminated: () -> Bool, request: () -> Bool
) -> ZenChangeResult {
    guard !isTerminated() else { return .unavailable }
    if isHidden() == hidden {
        guard !hidden,
            ZenRestoreRecord.waitForPendingChange(
                through: pendingHideThrough,
                observed: {
                    isTerminated() || isHidden()
                }), !isTerminated()
        else { return .unavailable }
    }
    // AppKit can report failure before the requested visibility change arrives.
    _ = request()
    let observed = confirmAccessibilityChange(timeout: zenApplicationVisibilityTimeout, processEvents: true) {
        isTerminated() || isHidden() == hidden
    }
    if isTerminated() { return .unavailable }
    return observed ? .changed : .failed
}

func restoreZenWindow<T>(
    _ id: CGWindowID, in windows: [CGWindowID: T]?, pendingThrough: Date? = nil,
    isMinimized: (T) -> Bool?, restore: (T) -> Void
) -> ZenChangeResult {
    guard let windows else { return .failed }
    guard let window = windows[id] else { return .unavailable }
    guard let minimized = isMinimized(window) else { return .failed }
    if !minimized && !ZenRestoreRecord.waitForPendingChange(through: pendingThrough, observed: { isMinimized(window) == true }) {
        return isMinimized(window) == false ? .unavailable : .failed
    }

    restore(window)
    let restored = confirmAccessibilityChange(timeout: zenWindowRestoreTimeout, processEvents: true) {
        isMinimized(window) == false
    }
    return restored ? .changed : .failed
}

func completeZenRestore(
    _ restore: () throws(WinchError) -> Void, preserveFocus: () -> Bool?
) throws(WinchError) {
    var errors: [String] = []
    do { try restore() } catch { errors.append(error.message) }
    if preserveFocus() == false { errors.append("Zen could not return focus to the previous window.") }
    if !errors.isEmpty { throw WinchError(errors.joined(separator: "\n")) }
}

func zenTargets(
    onScreen windows: [Window], focused: WindowIdentity, separateSpaces: Bool, displays: [CGRect]
) -> (applications: [pid_t], siblingWindows: [CGWindowID])? {
    guard let active = windows.first(where: { $0.id == focused.id && $0.pid == focused.pid }) else { return nil }
    let display = displayIndex(for: active.frame, in: displays)
    if separateSpaces && display == nil { return nil }

    var applications: [pid_t] = []
    var siblingWindows: [CGWindowID] = []
    var seenApps: Set<pid_t> = []
    for window in windows {
        if separateSpaces && displayIndex(for: window.frame, in: displays) != display { continue }
        if window.pid == focused.pid {
            if window.id != focused.id { siblingWindows.append(window.id) }
        } else if seenApps.insert(window.pid).inserted {
            applications.append(window.pid)
        }
    }
    return (applications, siblingWindows)
}

extension Desktop {
    package func toggleZen() throws(WinchError) {
        try withWindowLock { () throws(WinchError) in
            let storage: SharedSessionRecord
            var record: ZenRestoreRecord
            do {
                storage = try SharedSessionRecord(name: LoginSharedMemory.name(prefix: "winchzen1"))
                record = try ZenRestoreRecord.load(from: storage) {
                    try SharedSessionRecord(name: SharedWindowHistory.regionName())
                }
            } catch {
                throw WinchError("Could not read the Zen restore record: \(error.localizedDescription)")
            }

            func checkpoint(_ record: ZenRestoreRecord) throws(WinchError) {
                do { try storage.save(record) } catch {
                    throw WinchError("Could not save the Zen restore record: \(error.localizedDescription)")
                }
            }

            if !record.entries.isEmpty {
                try restoreZen(&record, checkpoint: checkpoint)
                return
            }

            guard let focused = focusedWindowIdentity,
                let targets = zenTargets(
                    onScreen: onScreenWindows(includeSmallWindows: true), focused: focused,
                    separateSpaces: NSScreen.screensHaveSeparateSpaces, displays: activeDisplayBounds()
                )
            else { throw WinchError("No focused window on the current Space for Zen.") }

            let windows: [CGWindowID: AccessibleWindow]
            if targets.siblingWindows.isEmpty {
                windows = [:]
            } else {
                guard let readable = readZenWindows(for: focused.pid) else {
                    throw WinchError("Zen could not read the focused app’s windows.")
                }
                windows = readable
            }
            let applications = targets.applications.compactMap { pid -> ZenChange? in
                guard let app = NSRunningApplication(processIdentifier: pid), !app.isHidden,
                    app.activationPolicy != .prohibited, let launchedAt = app.windowIdentityLaunchDate
                else { return nil }
                return .hideApplication(pid: pid, launchedAt: launchedAt)
            }
            let siblings = targets.siblingWindows.compactMap { id -> ZenChange? in
                guard windows[id]?.minimizedState == false else { return nil }
                return .minimizeWindow(WindowIdentity(pid: focused.pid, id: id, launchedAt: focused.launchedAt))
            }
            try record.enter(
                applications + siblings,
                apply: { change in
                    switch change {
                    case .hideApplication(let pid, let launchedAt):
                        guard let app = zenApplication(pid, launchedAt: launchedAt) else { return .unavailable }
                        return setZenApplicationHidden(true, isHidden: { app.isHidden }, isTerminated: { app.isTerminated }) {
                            app.hide()
                        }
                    case .minimizeWindow(let identity):
                        guard let window = windows[identity.id], window.minimizedState == false else { return .unavailable }
                        return window.minimize() ? .changed : .failed
                    }
                }, checkpoint: checkpoint)
        }
    }

    private func restoreZen(
        _ record: inout ZenRestoreRecord, checkpoint: (ZenRestoreRecord) throws(WinchError) -> Void
    ) throws(WinchError) {
        let focusBeforeRestore = focusedWindowIdentity
        // A Zen session minimizes windows in only one application.
        let minimizedApp = record.entries.lazy.compactMap { entry -> WindowIdentity? in
            if case .minimizeWindow(let identity) = entry.change { return identity }
            return nil
        }.first
        let windows = minimizedApp.flatMap { identity in
            zenApplication(identity.pid, launchedAt: identity.launchedAt) == nil ? nil : readZenWindows(for: identity.pid)
        }

        try completeZenRestore(
            { () throws(WinchError) in
                try record.leave(
                    restore: { entry in
                        switch entry.change {
                        case .hideApplication(let pid, let launchedAt):
                            guard let app = zenApplication(pid, launchedAt: launchedAt) else { return .unavailable }
                            return setZenApplicationHidden(
                                false, pendingHideThrough: entry.pendingThrough,
                                isHidden: { app.isHidden }, isTerminated: { app.isTerminated }
                            ) {
                                app.unhide()
                            }
                        case .minimizeWindow(let identity):
                            guard zenApplication(identity.pid, launchedAt: identity.launchedAt) != nil else { return .unavailable }
                            return restoreZenWindow(
                                identity.id, in: windows, pendingThrough: entry.pendingThrough,
                                isMinimized: { $0.minimizedState }, restore: { _ = $0.restore() })
                        }
                    }, checkpoint: checkpoint)
            },
            preserveFocus: {
                guard let identity = focusBeforeRestore, let original = focusedWindow,
                    zenApplication(identity.pid, launchedAt: identity.launchedAt) != nil
                else { return nil }
                let window: AccessibleWindow
                if original.id == identity.id {
                    window = original
                } else {
                    guard let available = readZenWindows(for: identity.pid) else { return false }
                    guard let match = available[identity.id] else { return nil }
                    window = match
                }
                return focus(window, for: identity.pid, timeout: zenFocusRestoreTimeout, visibleTarget: identity)
            })
    }

    private func readZenWindows(for pid: pid_t) -> [CGWindowID: AccessibleWindow]? {
        guard let windows = readAccessibleWindows(for: pid) else { return nil }
        return Dictionary(
            windows.compactMap { window in
                window.id.map { ($0, window) }
            }, uniquingKeysWith: { first, _ in first })
    }

    private func zenApplication(_ pid: pid_t, launchedAt: Date) -> NSRunningApplication? {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
            app.windowIdentityLaunchDate == launchedAt
        else { return nil }
        return app
    }
}
