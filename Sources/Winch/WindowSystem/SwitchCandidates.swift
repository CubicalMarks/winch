import AppKit
import CoreGraphics

struct SwitchCandidate {
    let identity: WindowIdentity
    let title: String
    let applicationName: String
    let icon: NSImage?
}

func orderedSwitchWindows(
    _ visible: [WindowIdentity], focused: WindowIdentity?, recent: [WindowIdentity], byApplication: Bool
) -> [WindowIdentity] {
    let visibleSet = Set(visible)
    var seenWindows: Set<WindowIdentity> = []
    var seenApplications: Set<pid_t> = []
    let ordered = [focused].compactMap { $0 } + recent + visible
    return ordered.filter { window in
        visibleSet.contains(window) && seenWindows.insert(window).inserted
            && (!byApplication || seenApplications.insert(window.pid).inserted)
    }
}

extension Desktop {
    func switchCandidates(
        focused: WindowIdentity?, recent: [WindowIdentity], pointer: CGPoint?, byApplication: Bool
    ) -> [SwitchCandidate] {
        var windows = visibleWindows()
        if let pointer {
            let displays = activeDisplayBounds()
            guard let display = displayIndex(for: CGRect(origin: pointer, size: .zero), in: displays) else { return [] }
            windows = windows.filter { displayIndex(for: $0.frame, in: displays) == display }
        }
        var applications: [pid_t: NSRunningApplication] = [:]
        var windowsByApplication: [pid_t: [CGWindowID: AccessibleWindow]] = [:]
        var candidates: [WindowIdentity: SwitchCandidate] = [:]
        var visible: [WindowIdentity] = []
        for window in windows {
            if windowsByApplication[window.pid] == nil {
                applications[window.pid] = NSRunningApplication(processIdentifier: window.pid)
                var accessible: [CGWindowID: AccessibleWindow] = [:]
                for item in accessibleWindows(for: window.pid) {
                    if let id = item.id { accessible[id] = item }
                }
                windowsByApplication[window.pid] = accessible
            }
            guard let app = applications[window.pid], let launchedAt = app.launchDate,
                let accessible = windowsByApplication[window.pid]?[window.id]
            else { continue }
            let identity = WindowIdentity(pid: window.pid, id: window.id, launchedAt: launchedAt)
            let name = app.localizedName ?? "Window"
            let title = accessible.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            candidates[identity] = SwitchCandidate(
                identity: identity, title: title.flatMap { $0.isEmpty ? nil : $0 } ?? name,
                applicationName: name, icon: app.icon
            )
            visible.append(identity)
        }
        return orderedSwitchWindows(visible, focused: focused, recent: recent, byApplication: byApplication)
            .compactMap { candidates[$0] }
    }
}
