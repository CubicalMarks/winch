import AppKit
import CoreGraphics
import Synchronization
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

final class SwitchDiscoveryTiming {
    private var previous = DispatchTime.now().uptimeNanoseconds
    private var phases: [String] = []

    func mark(_ phase: String) {
        let now = DispatchTime.now().uptimeNanoseconds
        phases.append("\(phase)=\(String(format: "%.2f", Double(now - previous) / 1e6))")
        previous = now
    }

    func report(windows: Int) {
        let line = "winch-discovery pid=\(getpid()) windows=\(windows) \(phases.joined(separator: " "))\n"
        FileHandle.standardError.write(Data(line.utf8))
    }
}

private struct SwitchWindowDetails: Sendable {
    let title: String?
    let minimized: Bool
}

private struct SwitchAppSnapshot: Sendable {
    var listed: [CGWindowID: SwitchWindowDetails] = [:]
    var restorable: [(Window, SwitchWindowDetails)] = []
}

private struct SwitchAppRequest: Sendable {
    let pid: pid_t
    let visible: Set<CGWindowID>
    let inactive: Set<CGWindowID>
    let hidden: Bool?

    func read(budget: AccessibilityReadBudget) -> SwitchAppSnapshot {
        var snapshot = SwitchAppSnapshot()
        for window in Desktop.readAccessibleWindows(for: pid, budget: budget) ?? [] {
            if budget.isExpired { break }
            guard let id = window.id else { continue }
            if visible.contains(id) || inactive.contains(id) {
                let minimized = !visible.contains(id) && window.isMinimized
                snapshot.listed[id] = SwitchWindowDetails(title: window.title, minimized: minimized)
            } else if let hidden, hidden || window.isMinimized, let frame = window.frame, frame.width > 50, frame.height > 50 {
                let details = SwitchWindowDetails(title: window.title, minimized: !hidden)
                snapshot.restorable.append((Window(pid: pid, frame: frame, id: id), details))
            }
        }
        return snapshot
    }
}

private func readSwitchAppSnapshots(_ requests: [SwitchAppRequest], budget: AccessibilityReadBudget) -> [pid_t: SwitchAppSnapshot] {
    let next = Mutex(0)
    let snapshots = Mutex([pid_t: SwitchAppSnapshot]())
    // Workers claim requests in display priority order. Accessibility handles
    // stay on their worker, while the main thread receives only window metadata.
    DispatchQueue.concurrentPerform(iterations: min(4, requests.count)) { _ in
        while !budget.isExpired {
            let index = next.withLock { index in
                defer { index += 1 }
                return index
            }
            guard requests.indices.contains(index) else { return }
            let request = requests[index]
            let snapshot = request.read(budget: budget)
            snapshots.withLock { $0[request.pid] = snapshot }
        }
    }
    return snapshots.withLock { $0 }
}

extension Desktop {
    func switchCandidates(
        windows: [Window],
        desktops: Spaces?,
        scope: SwitchDesktopScope,
        focused: WindowIdentity?,
        recent: [WindowIdentity],
        byApplication: Bool,
        budget: AccessibilityReadBudget,
        timing: SwitchDiscoveryTiming?,
        whileReadingApps: (@MainActor () -> Void)?,
        includesFrame: (CGRect) -> Bool
    ) -> [SwitchCandidate] {
        let visible = windows.filter { includesFrame($0.frame) }
        let inactive = scope == .all ? desktops?.windowsOnOtherDesktops(in: allWindows(), excluding: windows) ?? [] : []
        timing?.mark("space_membership")
        let regularApps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let hidden = Dictionary(regularApps.map { ($0.processIdentifier, $0.isHidden) }, uniquingKeysWith: { first, _ in first })
        let visibleByPID = Dictionary(grouping: visible, by: \.pid).mapValues { Set($0.map(\.id)) }
        let inactiveByPID = Dictionary(grouping: inactive, by: \.pid).mapValues { Set($0.map(\.id)) }
        var seenPIDs: Set<pid_t> = []
        let orderedPIDs = (visible.map(\.pid) + inactive.map(\.pid) + regularApps.map(\.processIdentifier)).filter {
            seenPIDs.insert($0).inserted
        }
        let requests = orderedPIDs.map { pid in
            SwitchAppRequest(pid: pid, visible: visibleByPID[pid] ?? [], inactive: inactiveByPID[pid] ?? [], hidden: hidden[pid])
        }
        timing?.mark("app_plan")
        let snapshots: [pid_t: SwitchAppSnapshot]
        if let whileReadingApps {
            let result = Mutex([pid_t: SwitchAppSnapshot]())
            let reads = DispatchGroup()
            DispatchQueue.global(qos: .userInitiated).async(group: reads) {
                let snapshots = readSwitchAppSnapshots(requests, budget: budget)
                result.withLock { $0 = snapshots }
            }
            // Screen enumeration stays on the main thread while workers read Accessibility.
            whileReadingApps()
            reads.wait()
            snapshots = result.withLock { $0 }
            timing?.mark("app_reads_and_display")
        } else {
            snapshots = readSwitchAppSnapshots(requests, budget: budget)
            timing?.mark("app_reads")
        }

        var resolved: [(window: Window, details: SwitchWindowDetails?, otherDesktop: Bool, needsRestore: Bool)] = []
        for window in visible {
            if let details = snapshots[window.pid]?.listed[window.id] {
                resolved.append((window, details, false, false))
            }
        }
        for window in inactive {
            let details = snapshots[window.pid]?.listed[window.id]
            resolved.append((window, details, true, details?.minimized == true))
        }
        // The Dock can own the visible representation of a minimized window.
        // Discover the actual window through its app's Accessibility list.
        var listed = Set(resolved.map { $0.window.id })
        for app in regularApps {
            for (restorable, details) in snapshots[app.processIdentifier]?.restorable ?? [] where !listed.contains(restorable.id) {
                guard
                    let (window, otherDesktop) = offscreenSwitchWindow(
                        pid: restorable.pid, id: restorable.id, frame: restorable.frame, scope: scope,
                        belongsToInactiveSpace: desktops?.isWindowOnInactiveDesktop(restorable.id) == true, includesFrame: includesFrame
                    )
                else { continue }
                listed.insert(restorable.id)
                resolved.append((window, details, otherDesktop, true))
            }
        }

        var applications: [pid_t: (app: NSRunningApplication, launchedAt: Date, kernelLaunch: Date?, hidden: Bool)] = [:]
        var eligible: [WindowIdentity: (window: Window, details: SwitchWindowDetails?)] = [:]
        var otherDesktops: Set<WindowIdentity> = []
        var hiddenOrMinimized: Set<WindowIdentity> = []
        var available: [WindowIdentity] = []
        for (window, details, otherDesktop, needsRestore) in resolved {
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
            if details == nil {
                guard otherDesktop, app.activationPolicy == .regular,
                    includesUnverifiedOtherDesktopWindow(appHidden: hidden, orderedIn: desktops?.isWindowOrderedIn(window.id))
                else { continue }
            }
            eligible[identity] = (window, details)
            if otherDesktop { otherDesktops.insert(identity) }
            if needsRestore || hidden { hiddenOrMinimized.insert(identity) }
            available.append(identity)
        }

        timing?.mark("resolve_windows")
        var presentation: [pid_t: (name: String, icon: NSImage?)] = [:]
        let candidates: [SwitchCandidate] = orderedSwitchWindows(
            available, focused: focused, recent: recent, byApplication: byApplication,
            otherDesktops: otherDesktops, hiddenOrMinimized: hiddenOrMinimized
        )
        .compactMap { identity in
            guard let (window, details) = eligible[identity], let (app, _, kernelLaunch, _) = applications[identity.pid] else {
                return nil
            }
            let (name, icon) = presentation[identity.pid] ?? (app.localizedName ?? "Window", app.icon)
            presentation[identity.pid] = (name, icon)
            let title = (details?.title ?? window.title)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return SwitchCandidate(
                identity: identity, title: title.flatMap { $0.isEmpty ? nil : $0 } ?? name,
                applicationName: name, icon: icon, size: window.frame.size, otherDesktop: otherDesktops.contains(identity),
                application: app, kernelLaunch: kernelLaunch
            )
        }
        timing?.mark("decorate_windows")
        return candidates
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
