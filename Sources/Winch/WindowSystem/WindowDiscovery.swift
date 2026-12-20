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

extension Desktop {
    // Capture identities once per batch. Re-resolve the AX element before each write.
    package func windowIdentities(for ids: Set<CGWindowID>) -> [CGWindowID: WindowIdentity] {
        var result: [CGWindowID: WindowIdentity] = [:]
        for window in allWindows() where ids.contains(window.id) {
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

    package func windowInfo(ids: Set<CGWindowID>? = nil, includeInactive: Bool = false, pid: pid_t? = nil) -> [WindowInfo] {
        let focused = focusedWindow?.id
        let displays = activeDisplayBounds()
        let spaces = Spaces()
        let visible = visibleWindows()
        let order = Dictionary(uniqueKeysWithValues: visible.enumerated().map { ($1.id, $0) })
        let owners = ids.map { Set(windowIdentities(for: $0).values.map(\.pid)) }
        let inactive = includeInactive || ids != nil ? spaces?.windowsOnOtherDesktops(in: allWindows(), excluding: visible) ?? [] : []
        var rows: [WindowInfo] = []
        var seen = Set<CGWindowID>()
        for app in NSWorkspace.shared.runningApplications {
            let owner = app.processIdentifier
            guard pid == nil || pid == owner, owners?.contains(owner) ?? (app.activationPolicy == .regular) else { continue }
            func append(_ id: CGWindowID, _ window: AccessibleWindow?, fallback: Window? = nil) {
                guard id != 0, ids?.contains(id) != false, seen.insert(id).inserted else { return }
                let minimized = window?.minimizedState
                let onScreen = order[id] != nil
                let other = onScreen ? false : spaces?.isWindowOnInactiveDesktop(id) == true
                guard !other || includeInactive || ids != nil else { return }
                guard onScreen || app.isHidden || minimized == true || other || id == focused || ids != nil else { return }
                let frame = window?.frame ?? fallback?.frame
                rows.append(
                    WindowInfo(
                        id: id, pid: owner, app: app.localizedName ?? "", bundle: app.bundleIdentifier,
                        title: window?.title ?? fallback?.title,
                        frame: frame.map { .init(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height) },
                        display: frame.flatMap { displayIndex(for: $0, in: displays) }.map { $0 + 1 },
                        desktop: spaces?.desktopNumber(for: id), focused: id == focused,
                        visible: onScreen && !app.isHidden && minimized != true,
                        hidden: app.isHidden, minimized: minimized, fullscreen: window?.fullscreenState))
            }
            for window in accessibleWindows(for: owner, budget: .init(duration: .milliseconds(150))) {
                if let id = window.id { append(id, window) }
            }
            for window in inactive where window.pid == owner && !seen.contains(window.id) {
                if app.isHidden || spaces?.isWindowOrderedIn(window.id) != false {
                    append(window.id, nil, fallback: window)
                }
            }
        }
        return rows.sorted {
            if $0.focused != $1.focused { return $0.focused }
            return (order[$0.id] ?? Int.max, $0.id) < (order[$1.id] ?? Int.max, $1.id)
        }
    }

    package func focusTarget() throws(WinchError) {
        try Self.withWindowHistory { (history) throws(WinchError) in
            guard let target = selection, targetIsCurrent(target.identity) else { throw WinchError("Window unavailable.") }
            let source = focusedWindowIdentity
            let identity = target.identity
            if let spaces = Spaces(), spaces.isWindowOnInactiveDesktop(identity.id), !spaces.reveal(identity) {
                throw WinchError("Could not switch to the window’s Space.")
            }
            if target.app.isHidden { target.app.unhide() }
            var resolved = target.window
            if resolved == nil {
                _ = confirmAccessibilityChange(timeout: .milliseconds(400), processEvents: true) {
                    resolved = findWindow(id: identity.id, pid: identity.pid)
                    return resolved != nil
                }
            }
            guard let window = resolved, !target.app.isTerminated else { throw WinchError("Window unavailable.") }
            if window.isMinimized && !window.restore() { throw WinchError("Could not restore the window.") }
            guard focus(window, for: identity.pid, timeout: .milliseconds(300), visibleTarget: identity) else {
                throw WinchError("Could not focus the window.")
            }
            history.recordFocus(from: source, to: identity)
            history.focusStackTraversal = nil
        }
    }
}
