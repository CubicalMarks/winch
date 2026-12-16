import AppKit
import CoreGraphics
import Winch

struct SwitchCandidate {
    let identity: WindowIdentity
    let title: String
    let applicationName: String
    let icon: NSImage?
    let size: CGSize
    var otherDesktop = false
    var application: NSRunningApplication?
    var kernelLaunch: Date?

    func matchesProcess(kernelLaunch observedKernelLaunch: Date?, appLaunch: @autoclosure () -> Date?) -> Bool {
        // Keep the existing identity for history and cached previews. Validate the
        // live process against the same source that identified it at discovery.
        if let kernelLaunch { return kernelLaunch == observedKernelLaunch }
        return appLaunch() == identity.launchedAt
    }
}

func orderedSwitchWindows(
    _ available: [WindowIdentity], focused: WindowIdentity?, recent: [WindowIdentity], byApplication: Bool,
    otherDesktops: Set<WindowIdentity> = [], hiddenOrMinimized: Set<WindowIdentity> = []
) -> [WindowIdentity] {
    let availableSet = Set(available)
    var seenWindows: Set<WindowIdentity> = []
    let ordered = [focused].compactMap { $0 } + recent + available
    var active: [WindowIdentity] = []
    var inactive: [WindowIdentity] = []
    var offscreen: [WindowIdentity] = []
    for window in ordered where availableSet.contains(window) && seenWindows.insert(window).inserted {
        if hiddenOrMinimized.contains(window) {
            offscreen.append(window)
        } else if otherDesktops.contains(window) {
            inactive.append(window)
        } else {
            active.append(window)
        }
    }
    let ranked = active + inactive + offscreen
    guard byApplication else { return ranked }
    var seenApplications: Set<pid_t> = []
    return ranked.filter { seenApplications.insert($0.pid).inserted }
}

func switchDisplayIndex(focusedFrame: CGRect?, pointer: CGPoint?, displays: [CGRect]) -> Int? {
    if let focusedFrame, !focusedFrame.isEmpty, let index = displayIndex(for: focusedFrame, in: displays) {
        return index
    }
    guard let pointer else { return nil }
    return displayIndex(for: CGRect(origin: pointer, size: .zero), in: displays)
}

func offscreenSwitchWindow(
    pid: pid_t, id: CGWindowID, frame: CGRect?, scope: SwitchDesktopScope,
    belongsToInactiveSpace: @autoclosure () -> Bool, includesFrame: (CGRect) -> Bool
) -> (window: Window, otherDesktop: Bool)? {
    guard id != kCGNullWindowID, let frame, frame.width > 50, frame.height > 50 else { return nil }
    let otherDesktop = belongsToInactiveSpace()
    guard otherDesktop ? scope == .all : includesFrame(frame) else { return nil }
    return (Window(pid: pid, frame: frame, id: id), otherDesktop)
}

func includesUnverifiedOtherDesktopWindow(appHidden: Bool, orderedIn: @autoclosure () -> Bool?) -> Bool {
    // Hidden apps can have genuine ordered-out windows. For visible apps,
    // a known ordered-out WindowServer record can outlive its closed window.
    appHidden || orderedIn() != false
}

extension Desktop {
    func switchCandidates(
        windows: [Window],
        desktops: SwitchDesktops?,
        scope: SwitchDesktopScope,
        focused: WindowIdentity?,
        recent: [WindowIdentity],
        byApplication: Bool,
        budget: AccessibilityReadBudget,
        includesFrame: (CGRect) -> Bool
    ) -> [SwitchCandidate] {
        typealias Snapshot = (ordered: [(CGWindowID, AccessibleWindow)], byID: [CGWindowID: AccessibleWindow])
        var windowsByApplication: [pid_t: Snapshot] = [:]
        func snapshot(for pid: pid_t) -> Snapshot {
            if let cached = windowsByApplication[pid] { return cached }
            let entries = accessibleWindows(for: pid, budget: budget).compactMap { item in item.id.map { ($0, item) } }
            let snapshot = (entries, Dictionary(entries, uniquingKeysWith: { _, last in last }))
            windowsByApplication[pid] = snapshot
            return snapshot
        }
        var resolved: [(window: Window, accessible: AccessibleWindow?, otherDesktop: Bool, needsRestore: Bool)] = []
        for window in windows where includesFrame(window.frame) {
            if let accessible = snapshot(for: window.pid).byID[window.id] {
                resolved.append((window, accessible, false, false))
            }
        }
        let otherDesktopWindows = scope == .all ? desktops?.windowsOnOtherDesktops(in: allWindows(), excluding: windows) ?? [] : []
        for window in otherDesktopWindows {
            let accessible = snapshot(for: window.pid).byID[window.id]
            resolved.append((window, accessible, true, accessible?.isMinimized == true))
        }
        // The Dock can own the visible representation of a minimized window.
        // Discover the actual window through its app's Accessibility list.
        var listed = Set(resolved.map { $0.window.id })
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if budget.isExpired { break }
            let hidden = app.isHidden
            for (id, accessible) in snapshot(for: app.processIdentifier).ordered where !listed.contains(id) {
                guard hidden || accessible.isMinimized,
                    let (window, otherDesktop) = offscreenSwitchWindow(
                        pid: app.processIdentifier, id: id, frame: accessible.frame, scope: scope,
                        belongsToInactiveSpace: desktops?.isWindowOnInactiveDesktop(id) == true, includesFrame: includesFrame
                    )
                else { continue }
                listed.insert(id)
                resolved.append((window, accessible, otherDesktop, true))
            }
        }

        var applications: [pid_t: (app: NSRunningApplication, launchedAt: Date, kernelLaunch: Date?, hidden: Bool)] = [:]
        var eligible: [WindowIdentity: (window: Window, accessible: AccessibleWindow?)] = [:]
        var otherDesktops: Set<WindowIdentity> = []
        var hiddenOrMinimized: Set<WindowIdentity> = []
        var available: [WindowIdentity] = []
        for (window, accessible, otherDesktop, needsRestore) in resolved {
            if applications[window.pid] == nil, let app = NSRunningApplication(processIdentifier: window.pid) {
                let kernelLaunch = processLaunchDate(for: window.pid)
                if let launchedAt = app.launchDate ?? kernelLaunch {
                    applications[window.pid] = (app, launchedAt, kernelLaunch, app.isHidden)
                }
            }
            guard let (app, launchedAt, _, hidden) = applications[window.pid]
            else { continue }
            let identity = WindowIdentity(pid: window.pid, id: window.id, launchedAt: launchedAt)
            guard eligible[identity] == nil else { continue }
            if accessible == nil {
                guard otherDesktop, app.activationPolicy == .regular,
                    includesUnverifiedOtherDesktopWindow(appHidden: hidden, orderedIn: desktops?.isWindowOrderedIn(window.id))
                else { continue }
            }
            eligible[identity] = (window, accessible)
            if otherDesktop { otherDesktops.insert(identity) }
            if needsRestore || hidden { hiddenOrMinimized.insert(identity) }
            available.append(identity)
        }

        var presentation: [pid_t: (name: String, icon: NSImage?)] = [:]
        return orderedSwitchWindows(
            available, focused: focused, recent: recent, byApplication: byApplication,
            otherDesktops: otherDesktops, hiddenOrMinimized: hiddenOrMinimized
        )
        .compactMap { identity in
            guard let (window, accessible) = eligible[identity], let (app, _, kernelLaunch, _) = applications[identity.pid] else {
                return nil
            }
            let (name, icon) = presentation[identity.pid] ?? (app.localizedName ?? "Window", app.icon)
            presentation[identity.pid] = (name, icon)
            let title = (accessible?.title ?? window.title)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return SwitchCandidate(
                identity: identity, title: title.flatMap { $0.isEmpty ? nil : $0 } ?? name,
                applicationName: name, icon: icon, size: window.frame.size, otherDesktop: otherDesktops.contains(identity),
                application: app, kernelLaunch: kernelLaunch
            )
        }
    }
}

extension Desktop {
    func windowForSwitch(_ identity: WindowIdentity, afterSpaceChange: Bool) throws(WinchError) -> AccessibleWindow {
        func isVisible() -> Bool {
            visibleWindows().contains { $0.id == identity.id && $0.pid == identity.pid }
        }

        var target: AccessibleWindow?
        if afterSpaceChange {
            let ready = confirmAccessibilityChange(timeout: .milliseconds(300), interval: 0.02, processEvents: true) {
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
            guard target.restore(),
                confirmAccessibilityChange(timeout: .milliseconds(500), interval: 0.02, processEvents: true, isVisible)
            else {
                throw WinchError("The selected window could not be restored.")
            }
        }
        return target
    }
}
