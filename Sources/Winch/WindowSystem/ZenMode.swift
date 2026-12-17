import AppKit
import CoreGraphics

enum ZenChange: Codable, Equatable {
    case hideApplication(pid: pid_t, launchedAt: Date)
    case minimizeWindow(WindowIdentity)
}

enum ZenChangeResult {
    case changed
    case unavailable
    case failed
}

private let zenApplicationVisibilityTimeout: Duration = .milliseconds(300)
private let zenWindowRestoreTimeout: Duration = .milliseconds(250)
private let zenFocusRestoreTimeout: Duration = .milliseconds(350)

func setZenApplicationHidden(
    _ hidden: Bool, isHidden: () -> Bool, isTerminated: () -> Bool, request: () -> Bool
) -> ZenChangeResult {
    guard !isTerminated(), isHidden() != hidden else { return .unavailable }
    // AppKit can report failure before the requested visibility change arrives.
    _ = request()
    let observed = confirmAccessibilityChange(timeout: zenApplicationVisibilityTimeout, processEvents: true) {
        isTerminated() || isHidden() == hidden
    }
    if isTerminated() { return .unavailable }
    return observed ? .changed : .failed
}

extension WindowHistory {
    mutating func enterZen(
        _ changes: [ZenChange], apply: (ZenChange) -> ZenChangeResult,
        checkpoint: (WindowHistory) throws(WinchError) -> Void
    ) throws(WinchError) {
        var failures = 0
        for change in changes {
            // Save the restoration record before asking macOS to change visibility.
            zenChanges = (zenChanges ?? []) + [change]
            try checkpoint(self)
            switch apply(change) {
            case .changed:
                continue
            case .unavailable:
                break
            case .failed:
                failures += 1
            }
            forgetZenChange(change)
            try checkpoint(self)
        }
        if failures > 0 { throw WinchError("Zen could not hide or minimize \(failures) item(s).") }
    }

    mutating func leaveZen(
        restore: (ZenChange) -> ZenChangeResult, checkpoint: (WindowHistory) throws(WinchError) -> Void
    ) throws(WinchError) {
        for change in (zenChanges ?? []).reversed() {
            if case .failed = restore(change) { continue }
            forgetZenChange(change)
            try checkpoint(self)
        }
        if let zenChanges {
            throw WinchError("Zen could not restore \(zenChanges.count) item(s). Run winch zen to retry.")
        }
    }

    private mutating func forgetZenChange(_ change: ZenChange) {
        zenChanges?.removeAll { $0 == change }
        if zenChanges?.isEmpty == true { zenChanges = nil }
    }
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
        try withWindowHistory { (history, checkpoint) throws(WinchError) in
            if history.zenChanges != nil {
                let focusBeforeRestore = focusedWindowIdentity
                defer {
                    if let identity = focusBeforeRestore, let window = focusedWindow, window.id == identity.id,
                        zenApplication(identity.pid, launchedAt: identity.launchedAt) != nil
                    {
                        _ = focus(window, for: identity.pid, timeout: zenFocusRestoreTimeout, visibleTarget: identity)
                    }
                }
                // A Zen session minimizes windows in only one application.
                var windows: [CGWindowID: AccessibleWindow]?
                try history.leaveZen(
                    restore: { change in
                        switch change {
                        case .hideApplication(let pid, let launchedAt):
                            guard let app = zenApplication(pid, launchedAt: launchedAt) else { return .unavailable }
                            return setZenApplicationHidden(false, isHidden: { app.isHidden }, isTerminated: { app.isTerminated }) {
                                app.unhide()
                            }
                        case .minimizeWindow(let identity):
                            guard zenApplication(identity.pid, launchedAt: identity.launchedAt) != nil else { return .unavailable }
                            if windows == nil { windows = zenWindows(for: identity.pid) }
                            guard let window = windows?[identity.id], window.minimizedState == true else { return .unavailable }
                            _ = window.restore()
                            let restored = confirmAccessibilityChange(timeout: zenWindowRestoreTimeout, processEvents: true) {
                                window.minimizedState != true
                            }
                            return restored ? .changed : .failed
                        }
                    }, checkpoint: checkpoint)
                return
            }

            guard let focused = focusedWindowIdentity,
                let targets = zenTargets(
                    onScreen: onScreenWindows(includeSmallWindows: true), focused: focused,
                    separateSpaces: NSScreen.screensHaveSeparateSpaces, displays: activeDisplayBounds()
                )
            else { throw WinchError("No focused window on the current Space for Zen.") }

            let windows = targets.siblingWindows.isEmpty ? [:] : zenWindows(for: focused.pid)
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
            try history.enterZen(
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

    private func zenWindows(for pid: pid_t) -> [CGWindowID: AccessibleWindow] {
        Dictionary(
            accessibleWindows(for: pid).compactMap { window in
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
