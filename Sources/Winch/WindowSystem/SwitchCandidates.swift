import AppKit
import CoreGraphics

struct SwitchCandidate {
    let identity: WindowIdentity
    let title: String
    let applicationName: String
    let icon: NSImage?
    let size: CGSize
    var otherDesktop = false
}

func orderedSwitchWindows(
    _ available: [WindowIdentity], focused: WindowIdentity?, recent: [WindowIdentity], byApplication: Bool
) -> [WindowIdentity] {
    let availableSet = Set(available)
    var seenWindows: Set<WindowIdentity> = []
    var seenApplications: Set<pid_t> = []
    let ordered = [focused].compactMap { $0 } + recent + available
    return ordered.filter { window in
        availableSet.contains(window) && seenWindows.insert(window).inserted
            && (!byApplication || seenApplications.insert(window.pid).inserted)
    }
}

func switchDisplayIndex(focusedFrame: CGRect?, pointer: CGPoint?, displays: [CGRect]) -> Int? {
    if let focusedFrame, !focusedFrame.isEmpty, let index = displayIndex(for: focusedFrame, in: displays) {
        return index
    }
    guard let pointer else { return nil }
    return displayIndex(for: CGRect(origin: pointer, size: .zero), in: displays)
}

func hiddenSwitchWindow(pid: pid_t, id: CGWindowID?, frame: CGRect?, minimized: Bool) -> Window? {
    guard !minimized, let id, id != kCGNullWindowID, let frame, frame.width > 50, frame.height > 50 else { return nil }
    return Window(pid: pid, frame: frame, id: id)
}

extension Desktop {
    func switchCandidates(
        windows: [Window],
        otherDesktopWindows: [Window] = [],
        focused: WindowIdentity?,
        recent: [WindowIdentity],
        byApplication: Bool,
        includesFrame: (CGRect) -> Bool
    ) -> [SwitchCandidate] {
        var windowsByApplication: [pid_t: [CGWindowID: AccessibleWindow]] = [:]
        func accessibleWindow(for window: Window) -> AccessibleWindow? {
            if windowsByApplication[window.pid] == nil {
                var accessible: [CGWindowID: AccessibleWindow] = [:]
                for item in accessibleWindows(for: window.pid) {
                    if let id = item.id { accessible[id] = item }
                }
                windowsByApplication[window.pid] = accessible
            }
            return windowsByApplication[window.pid]?[window.id]
        }
        var resolved: [(window: Window, accessible: AccessibleWindow?)] = []
        for window in windows where includesFrame(window.frame) {
            if let accessible = accessibleWindow(for: window) {
                resolved.append((window, accessible))
            }
        }
        let otherIDs = Set(otherDesktopWindows.map(\.id))
        for window in otherDesktopWindows {
            let accessible = accessibleWindow(for: window)
            if accessible?.isMinimized != true {
                resolved.append((window, accessible))
            }
        }
        for app in NSWorkspace.shared.runningApplications where app.isHidden && app.activationPolicy == .regular {
            for accessible in accessibleWindows(for: app.processIdentifier) {
                guard
                    let window = hiddenSwitchWindow(
                        pid: app.processIdentifier, id: accessible.id, frame: accessible.frame, minimized: accessible.isMinimized
                    ), includesFrame(window.frame)
                else { continue }
                resolved.append((window, accessible))
            }
        }

        var applications: [pid_t: NSRunningApplication] = [:]
        var candidates: [WindowIdentity: SwitchCandidate] = [:]
        var available: [WindowIdentity] = []
        for (window, accessible) in resolved {
            let app = applications[window.pid] ?? NSRunningApplication(processIdentifier: window.pid)
            applications[window.pid] = app
            guard let app, let launchedAt = app.windowIdentityLaunchDate
            else { continue }
            let identity = WindowIdentity(pid: window.pid, id: window.id, launchedAt: launchedAt)
            guard candidates[identity] == nil else { continue }
            let otherDesktop = otherIDs.contains(window.id)
            guard accessible != nil || (otherDesktop && app.activationPolicy == .regular) else { continue }
            let name = app.localizedName ?? "Window"
            let title = (accessible?.title ?? window.title)?.trimmingCharacters(in: .whitespacesAndNewlines)
            candidates[identity] = SwitchCandidate(
                identity: identity, title: title.flatMap { $0.isEmpty ? nil : $0 } ?? name,
                applicationName: name, icon: app.icon, size: window.frame.size, otherDesktop: otherDesktop
            )
            available.append(identity)
        }
        return orderedSwitchWindows(available, focused: focused, recent: recent, byApplication: byApplication)
            .compactMap { candidates[$0] }
    }
}
