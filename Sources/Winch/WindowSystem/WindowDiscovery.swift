import AppKit

package struct WindowInfo: Encodable {
    package struct Frame: Encodable {
        package let x, y, width, height: CGFloat
    }

    package let id: CGWindowID
    package let pid: pid_t
    package let app: String
    package let bundle: String?
    package let title: String?
    package let frame: Frame?
    package let display: Int?
    package let desktop: Int?
    package let focused: Bool
    package let visible: Bool
    package let hidden: Bool
    package let minimized: Bool?
    package let fullscreen: Bool?
}

private struct AppInfo {
    let pid: pid_t
    let name: String
    let bundle: String?
    let hidden: Bool
}

private struct WindowDetails {
    let id: CGWindowID
    let requiresInactiveSpace: Bool
    let minimized: Bool?
    let frame: CGRect?
    let title: String?
    let fullscreen: Bool?
}

extension Desktop {
    // Capture identities once per batch. Re-resolve the AX element before each write.
    package func windowIdentities(for ids: Set<CGWindowID>) -> [CGWindowID: WindowIdentity] {
        windowIdentities(for: ids, in: allWindows())
    }

    private func windowIdentities(for ids: Set<CGWindowID>, in windows: [Window]) -> [CGWindowID: WindowIdentity] {
        var result: [CGWindowID: WindowIdentity] = [:]
        for window in windows where ids.contains(window.id) {
            result[window.id] = identity(for: window)
        }
        // Minimized windows may only be listed by their owning application.
        if result.count < ids.count {
            for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
                guard let date = app.windowIdentityLaunchDate else { continue }
                let pid = app.processIdentifier
                for window in accessibleWindows(for: pid, budget: .init(duration: .milliseconds(100))) {
                    guard let id = window.id, ids.contains(id), result[id] == nil else { continue }
                    result[id] = WindowIdentity(pid: pid, id: id, launchedAt: date)
                }
                if result.count == ids.count { break }
            }
        }
        return result
    }

    package func windowInfo(
        ids: Set<CGWindowID>? = nil, spaces: Spaces? = Spaces(), includeInactive: Bool = false, pid: pid_t? = nil,
        visible: [Window]? = nil, matchesApplication: (String, String?) -> Bool = { _, _ in true }
    ) -> [WindowInfo] {
        let focused = focusedWindow?.id
        let displays = activeDisplayBounds()
        let visible = visible ?? visibleWindows()
        let order = Dictionary(uniqueKeysWithValues: visible.enumerated().map { ($1.id, $0) })
        let includeOtherSpaces = includeInactive || ids != nil
        let all = includeOtherSpaces ? allWindows() : []
        let owners = ids.map { Set(windowIdentities(for: $0, in: all).values.map(\.pid)) }
        let offscreen = Dictionary(grouping: all.filter { order[$0.id] == nil }, by: \.pid)
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> AppInfo? in
            let owner = app.processIdentifier
            guard pid == nil || pid == owner, owners?.contains(owner) ?? (app.activationPolicy == .regular) else { return nil }
            let name = app.localizedName ?? ""
            let bundle = app.bundleIdentifier
            guard matchesApplication(name, bundle) else { return nil }
            return AppInfo(pid: owner, name: name, bundle: bundle, hidden: app.isHidden)
        }

        // Finish each app's AX reads within its own budget. Only values leave the worker.
        let snapshots = readApps(apps) { app -> [WindowDetails] in
            let budget = AccessibilityReadBudget(duration: .milliseconds(150))
            let windows = Self.readAccessibleWindows(for: app.pid, budget: budget, retryCannotComplete: true) ?? []
            return windows.compactMap { window in
                guard let id = window.id, id != 0, ids?.contains(id) != false else { return nil }
                let minimized = window.minimizedState
                let requiresInactiveSpace = order[id] == nil && !app.hidden && minimized != true && id != focused && ids == nil
                guard !requiresInactiveSpace || includeInactive else { return nil }
                return WindowDetails(
                    id: id, requiresInactiveSpace: requiresInactiveSpace, minimized: minimized, frame: window.frame,
                    title: window.title, fullscreen: window.fullscreenState)
            }
        }

        var rows: [WindowInfo] = []
        var seen = Set<CGWindowID>()
        for (app, windows) in zip(apps, snapshots) {
            func append(_ id: CGWindowID, _ window: WindowDetails?, fallback: Window? = nil) {
                guard id != 0, ids?.contains(id) != false, seen.insert(id).inserted else { return }
                let minimized = window?.minimized
                let onScreen = order[id] != nil
                let location = spaces?.location(of: id)
                let other = !onScreen && location?.inactive == true
                if let window {
                    guard other ? includeOtherSpaces : !window.requiresInactiveSpace else { return }
                } else {
                    guard other else { return }
                    if !app.hidden, spaces?.isWindowOrderedIn(id) == false { return }
                }
                let frame = window?.frame ?? fallback?.frame
                rows.append(
                    WindowInfo(
                        id: id, pid: app.pid, app: app.name, bundle: app.bundle,
                        title: window?.title ?? fallback?.title,
                        frame: frame.map(WindowInfo.Frame.init),
                        display: frame.flatMap { displayIndex(for: $0, in: displays) }.map { $0 + 1 },
                        desktop: location?.number, focused: id == focused,
                        visible: onScreen && !app.hidden && minimized != true,
                        hidden: app.hidden, minimized: minimized, fullscreen: window?.fullscreen))
            }
            for window in windows { append(window.id, window) }
            for window in offscreen[app.pid] ?? [] {
                append(window.id, nil, fallback: window)
            }
        }
        return rows.sorted {
            if $0.focused != $1.focused { return $0.focused }
            return (order[$0.id] ?? Int.max, $0.id) < (order[$1.id] ?? Int.max, $1.id)
        }
    }
}

extension Desktop {
    package func windowForFocus(
        _ identity: WindowIdentity, app: NSRunningApplication, onOtherSpace: Bool, spaces: Spaces?, restore: Bool = true
    )
        throws(WinchError) -> AccessibleWindow
    {
        if onOtherSpace {
            guard let spaces, spaces.reveal(identity) else { throw WinchError("Could not switch to the selected desktop.") }
        }
        if app.isHidden {
            guard restore else { throw .windowNotShown }
            app.unhide()
        }

        func isVisible() -> Bool {
            visibleWindows().contains { $0.id == identity.id && $0.pid == identity.pid }
        }

        let visibilityPollInterval: TimeInterval = 0.02
        var target: AccessibleWindow?
        if onOtherSpace {
            let ready = confirmAccessibilityChange(timeout: .milliseconds(300), interval: visibilityPollInterval, processEvents: true) {
                if target == nil { target = findWindow(id: identity.id, pid: identity.pid) }
                guard let target else { return false }
                return target.isMinimized || isVisible()
            }
            guard ready else { throw WinchError("The selected window is no longer available.") }
        } else {
            target = findWindow(id: identity.id, pid: identity.pid)
        }
        guard let target else { throw WinchError("The selected window is no longer available.") }

        if target.isMinimized {
            guard restore else { throw .windowNotShown }
            guard target.restore(),
                confirmAccessibilityChange(timeout: .milliseconds(500), interval: visibilityPollInterval, processEvents: true, isVisible)
            else {
                throw WinchError("The selected window could not be restored.")
            }
        }
        guard !app.isTerminated else { throw WinchError("The selected window is no longer available.") }
        return target
    }

    package func focusTarget() throws(WinchError) {
        try Self.withWindowHistory { (history) throws(WinchError) in
            let source = focusedWindowIdentity
            let destination = try focusSelection()
            history.recordFocus(from: source, to: destination)
        }
    }

    // The caller holds the history lock and records the change after focus succeeds.
    package func focusSelection(restore: Bool = true, visibleOnly: Bool = false) throws(WinchError) -> WindowIdentity {
        guard let target = selection, targetIsCurrent(target.identity) else { throw WinchError("Window unavailable.") }
        let identity = target.identity
        let spaces = Spaces()
        let other = spaces?.isWindowOnInactiveDesktop(identity.id) == true
        if visibleOnly && (other || !identity.isVisible(in: visibleWindows())) { throw .windowNotShown }
        // Skip known hidden or minimized windows before switching Spaces.
        if other, !restore, target.app.isHidden || target.window?.isMinimized == true { throw .windowNotShown }
        let window = try windowForFocus(identity, app: target.app, onOtherSpace: other, spaces: spaces, restore: restore)
        guard focus(window, for: identity.pid, timeout: Desktop.directFocusTimeout, visibleTarget: identity) else {
            throw WinchError("Could not focus the window.")
        }
        return identity
    }
}

extension WindowInfo.Frame {
    package init(_ rect: CGRect) {
        self.init(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    }
}
