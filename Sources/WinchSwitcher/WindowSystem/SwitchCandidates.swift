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
    var wasFocused = false
    var otherDesktop = false
    var inactiveDesktopNumber: Int?
    var minimized = false
    var hidden = false
    var hiddenOrMinimized: Bool { hidden || minimized }
    var application: NSRunningApplication?
    var kernelLaunch: Date?

    @MainActor
    var liveApplication: NSRunningApplication? {
        guard let application, !application.isTerminated,
            matchesProcess(
                kernelLaunch: processLaunchDate(for: identity.pid),
                appLaunch: NSRunningApplication(processIdentifier: identity.pid)?.windowIdentityLaunchDate)
        else { return nil }
        return application
    }

    var accessibilityLabel: String {
        var label = "\(title), \(applicationName)"
        if minimized { label += ", minimized" }
        if hidden { label += ", hidden" }
        guard let desktopNumber = inactiveDesktopNumber else { return label }
        return "\(label), Desktop \(desktopNumber)"
    }

    func matchesProcess(kernelLaunch observedKernelLaunch: Date?, appLaunch: @autoclosure () -> Date?) -> Bool {
        // Keep the existing identity for history and cached previews. Validate the
        // live process against the same source that identified it at discovery.
        if let kernelLaunch { return kernelLaunch == observedKernelLaunch }
        return appLaunch() == identity.launchedAt
    }
}

enum SwitchAction: Equatable {
    case close(WindowIdentity)
    case quit(pid_t)
    case minimize(WindowIdentity, Bool)
    case hide(pid_t, Bool)

    func includes(_ identity: WindowIdentity) -> Bool {
        switch self {
        case .close(let window), .minimize(let window, _): identity == window
        case .quit(let pid), .hide(let pid, _): identity.pid == pid
        }
    }

    enum Outcome { case confirmed, rejected, timedOut }

    // Wait for the app to confirm a change before updating the picker.
    @MainActor
    func perform(on candidate: SwitchCandidate) async -> Outcome {
        guard !Task.isCancelled, includes(candidate.identity), let app = candidate.liveApplication else { return .rejected }
        switch self {
        case .quit:
            guard app.terminate() else { return .rejected }
            return await Self.waitForConfirmation { _ in app.isTerminated }
        case .hide(_, let hidden):
            return app.setHidden(hidden) ? .confirmed : .timedOut
        case .close(let identity), .minimize(let identity, _):
            guard let (window, unlisted) = await AccessibleWindow.switchTarget(identity, otherDesktop: candidate.otherDesktop),
                !Task.isCancelled, candidate.liveApplication != nil
            else { return .rejected }
            if case .minimize(_, let minimized) = self {
                guard window.setMinimized(minimized, willConfirm: true) else { return .rejected }
                return await Self.waitForConfirmation { remaining in window.minimizedState(within: remaining) == minimized }
            }
            guard window.requestClose() else { return .rejected }
            let target = SwitchAccessibilityWindow(window: window)
            return await Self.waitForConfirmation { remaining in
                if app.isTerminated { return true }
                return await Self.isClosed(target, pid: identity.pid, unlisted: unlisted, remaining: remaining)
            }
        }
    }

    @concurrent
    private static func isClosed(_ target: SwitchAccessibilityWindow, pid: pid_t, unlisted: Bool, remaining: Duration) async -> Bool {
        let budget = AccessibilityReadBudget(duration: min(remaining, .milliseconds(100)))
        // Absence from AXWindows proves nothing if the window was never listed.
        if unlisted { return target.window.isInvalid(budget: budget) }
        return confirmsClose(of: target.window, in: Desktop.readAccessibleWindows(for: pid, budget: budget))
    }

    static func confirmsClose(of target: AccessibleWindow, in windows: [AccessibleWindow]?) -> Bool {
        // Compare the exact element we pressed. Unrelated windows may have unreadable IDs.
        guard let windows else { return false }
        return !windows.contains(where: target.matches)
    }

    @MainActor
    private static func waitForConfirmation(_ confirmed: @MainActor (Duration) async -> Bool) async -> Outcome {
        let deadline = ContinuousClock.now + .seconds(2)
        while !Task.isCancelled {
            let remaining = ContinuousClock.now.duration(to: deadline)
            guard remaining > .zero else { break }
            if await confirmed(remaining) { return .confirmed }
            try? await Task.sleep(until: min(deadline, ContinuousClock.now + .milliseconds(50)), clock: .continuous)
        }
        return .timedOut
    }
}

func orderedSwitchWindows(
    _ available: [WindowIdentity], focused: WindowIdentity?, recent: [WindowIdentity],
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
    return active + inactive + offscreen
}

func switchDisplayIndex(focusedFrame: CGRect?, pointer: @autoclosure () -> CGPoint?, displays: [CGRect]) -> Int? {
    if let focusedFrame, !focusedFrame.isEmpty, let index = displayIndex(for: focusedFrame, in: displays) {
        return index
    }
    guard let pointer = pointer() else { return nil }
    return displayIndex(for: CGRect(origin: pointer, size: .zero), in: displays)
}

func offscreenSwitchWindow(
    pid: pid_t, id: CGWindowID, frame: CGRect?, scope: SwitchDesktopScope,
    belongsToInactiveSpace: @autoclosure () -> Bool, includesFrame: (CGRect) -> Bool
) -> (window: Window, otherDesktop: Bool)? {
    guard id != kCGNullWindowID, let frame, frame.isNavigationSize else { return nil }
    let otherDesktop = belongsToInactiveSpace()
    guard otherDesktop ? scope == .all : includesFrame(frame) else { return nil }
    return (Window(pid: pid, frame: frame, id: id), otherDesktop)
}

func includesUnverifiedOtherDesktopWindow(appHidden: Bool, orderedIn: @autoclosure () -> Bool?) -> Bool {
    // Hidden apps can have genuine ordered-out windows. For visible apps,
    // a known ordered-out WindowServer record can outlive its closed window.
    appHidden || orderedIn() != false
}

// Start a WindowServer or Accessibility read while the main thread does
// independent AppKit work. No main-thread callbacks are needed to finish it.
final class SwitchRead<Value: Sendable>: Sendable {
    private let group = DispatchGroup()
    private let result = Mutex<Value?>(nil)

    init(_ read: @escaping @Sendable () -> Value) {
        DispatchQueue.global(qos: .userInitiated).async(group: group) { [self] in
            let value = read()
            result.withLock { $0 = value }
        }
    }

    func wait() -> Value {
        group.wait()
        return result.withLock { $0! }
    }
}

struct SwitchWindowList: Sendable {
    let visible: [Window]
    let all: [Window]

    init(scope: SwitchDesktopScope) {
        visible = Desktop.windowList(onScreenOnly: true, forNavigation: true)
        all = scope == .all ? Desktop.windowList(onScreenOnly: false, forNavigation: true) : []
    }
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

protocol SwitchDiscoveryWindow: Sendable {
    var id: CGWindowID? { get }
    var isMinimized: Bool? { get }
    var frame: CGRect? { get }
    var title: String? { get }
}

// Discovery and title reads run in consecutive phases. Each handle is used by
// one worker at a time, and the identifying worker finishes before title reads start.
private struct SwitchAccessibilityWindow: SwitchDiscoveryWindow, @unchecked Sendable {
    let window: AccessibleWindow
    var id: CGWindowID? { window.id }
    var isMinimized: Bool? { window.minimizedState }
    var frame: CGRect? { window.frame }
    var title: String? { window.title }
}

struct SwitchAppSnapshot: Sendable {
    var needsRetry = false
    var listed: [CGWindowID: Bool] = [:]
    var restorable: [Window] = []
    var titles: [CGWindowID: String] = [:]
}

struct SwitchAppRequest: Sendable {
    let pid: pid_t
    let visible: Set<CGWindowID>
    let inactive: Set<CGWindowID>
    let hidden: Bool?
}

func readSwitchAppSnapshots<Accessible: SwitchDiscoveryWindow>(
    _ requests: [SwitchAppRequest], budgetExpired: @Sendable () -> Bool, windowsForApp: @Sendable (pid_t) -> [Accessible]?
) -> [pid_t: SwitchAppSnapshot] {
    let identified = readSwitchApps(requests) { request in
        var snapshot = SwitchAppSnapshot()
        var titleWindows: [(CGWindowID, Accessible)] = []
        let windows = budgetExpired() ? nil : windowsForApp(request.pid)
        var incomplete = windows == nil
        for window in windows ?? [] {
            if budgetExpired() {
                incomplete = true
                break
            }
            guard let id = window.id else {
                incomplete = true
                continue
            }
            if request.visible.contains(id) || request.inactive.contains(id) {
                snapshot.listed[id] = !request.visible.contains(id) && window.isMinimized == true
            } else {
                guard let hidden = request.hidden else { continue }
                let minimized = window.isMinimized
                if !hidden && minimized != true {
                    if minimized == nil { incomplete = true }
                    continue
                }
                guard let frame = window.frame else {
                    incomplete = true
                    continue
                }
                guard frame.isNavigationSize else { continue }
                snapshot.listed[id] = minimized == true
                snapshot.restorable.append(Window(pid: request.pid, frame: frame, id: id))
            }
            titleWindows.append((id, window))
        }
        // During minimization an app may stop answering Accessibility. Keep its
        // on-screen windows from WindowServer, but don't infer off-screen ones.
        if incomplete && request.hidden == false {
            snapshot.needsRetry = true
            for id in request.visible { snapshot.listed[id] = false }
        }
        return (request.pid, snapshot, titleWindows)
    }
    // Optional labels can use the remaining budget once every worker has finished identifying windows.
    let snapshots = readSwitchApps(identified) { pid, discovered, titleWindows in
        var snapshot = discovered
        for (id, window) in titleWindows {
            if budgetExpired() { break }
            snapshot.titles[id] = window.title
        }
        return (pid, snapshot)
    }
    return Dictionary(uniqueKeysWithValues: snapshots)
}

private func readSwitchApps<Input: Sendable, Output: Sendable>(
    _ inputs: [Input], read: @Sendable (Input) -> Output
) -> [Output] {
    let next = Mutex(0)
    let results = Mutex([Output?](repeating: nil, count: inputs.count))
    // Workers claim requests in display priority order.
    DispatchQueue.concurrentPerform(iterations: min(4, inputs.count)) { _ in
        while true {
            let index = next.withLock { index in
                defer { index += 1 }
                return index
            }
            guard inputs.indices.contains(index) else { return }
            let result = read(inputs[index])
            results.withLock { $0[index] = result }
        }
    }
    return results.withLock { $0.compactMap { $0 } }
}

private func readSwitchAppSnapshots(_ requests: [SwitchAppRequest], budget: AccessibilityReadBudget) -> [pid_t: SwitchAppSnapshot] {
    readSwitchAppSnapshots(
        requests, budgetExpired: { budget.isExpired },
        windowsForApp: { pid in
            Desktop.readAccessibleWindows(for: pid, budget: budget)?.map { SwitchAccessibilityWindow(window: $0) }
        }
    )
}

func switchRetryRequests(
    _ requests: [SwitchAppRequest], snapshots: [pid_t: SwitchAppSnapshot]
) -> [SwitchAppRequest] {
    requests.compactMap { request in
        guard snapshots[request.pid]?.needsRetry == true else { return nil }
        // The retry only collects restorable windows. The original lists may be stale.
        return SwitchAppRequest(pid: request.pid, visible: [], inactive: [], hidden: request.hidden)
    }
}

@concurrent
private func retrySwitchApps(_ requests: [SwitchAppRequest]) async -> [pid_t: SwitchAppSnapshot] {
    readSwitchAppSnapshots(requests, budget: AccessibilityReadBudget(duration: SwitchCommand.discoveryTimeout))
}

typealias SwitchRetry = @MainActor () async -> [SwitchCandidate]

extension Desktop {
    func switchCandidates(
        windows: SwitchWindowList,
        desktops: Spaces?,
        scope: SwitchDesktopScope,
        focused: WindowIdentity?,
        recent: [WindowIdentity],
        budget: AccessibilityReadBudget,
        timing: SwitchDiscoveryTiming?,
        whileReadingApps: (@MainActor () -> Void)?,
        includesFrame: @escaping (CGRect) -> Bool
    ) -> (candidates: [SwitchCandidate], retry: SwitchRetry?) {
        let visible = windows.visible.filter { includesFrame($0.frame) }
        let regularApps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        var resolver = SwitchResolver(
            desktops: desktops, scope: scope, focused: focused, recent: recent,
            regularApps: regularApps, includesFrame: includesFrame)
        let visibleIDs = scope == .all ? Set(windows.visible.map(\.id)) : []
        let inactive = windows.all.filter { !visibleIDs.contains($0.id) && resolver.onOtherDesktop($0.id) }
        timing?.mark("space_membership")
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
            let reads = SwitchRead { readSwitchAppSnapshots(requests, budget: budget) }
            whileReadingApps()
            snapshots = reads.wait()
            timing?.mark("app_reads_and_display")
        } else {
            snapshots = readSwitchAppSnapshots(requests, budget: budget)
            timing?.mark("app_reads")
        }

        let candidates = resolver.resolve(snapshots, visible: visible, inactive: inactive, timing: timing)
        let retry = switchRetryRequests(
            requests, snapshots: snapshots)
        guard !retry.isEmpty else { return (candidates, nil) }

        // Only wait inline if there is nothing to present while the app finishes minimizing.
        let delay: TimeInterval = 0.35
        if candidates.isEmpty {
            Thread.sleep(forTimeInterval: delay)
            let recovered = readSwitchAppSnapshots(retry, budget: AccessibilityReadBudget(duration: SwitchCommand.discoveryTimeout))
            return (resolver.resolve(recovered), nil)
        }
        return (
            candidates,
            {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return [] }
                let recovered = await retrySwitchApps(retry)
                return resolver.resolve(recovered)
            }
        )
    }
}

@MainActor
private struct SwitchResolver {
    let desktops: Spaces?
    let scope: SwitchDesktopScope
    let focused: WindowIdentity?
    let recent: [WindowIdentity]
    let regularApps: [NSRunningApplication]
    let includesFrame: (CGRect) -> Bool
    var desktopNumbers: [CGWindowID: Int] = [:]

    mutating func onOtherDesktop(_ id: CGWindowID) -> Bool {
        guard let location = desktops?.inactiveLocation(of: id), location.inactive else { return false }
        desktopNumbers[id] = location.number
        return true
    }

    mutating func resolve(
        _ snapshots: [pid_t: SwitchAppSnapshot], visible: [Window] = [], inactive: [Window] = [], timing: SwitchDiscoveryTiming? = nil
    ) -> [SwitchCandidate] {
        var resolved: [(window: Window, verified: Bool, otherDesktop: Bool)] = []
        for window in visible where snapshots[window.pid]?.listed[window.id] != nil {
            resolved.append((window, true, false))
        }
        for window in inactive {
            resolved.append((window, snapshots[window.pid]?.listed[window.id] != nil, true))
        }
        // The Dock can own the visible representation of a minimized window.
        // Discover the actual window through its app's Accessibility list.
        var listed = Set(resolved.map { $0.window.id })
        for app in regularApps {
            for restorable in snapshots[app.processIdentifier]?.restorable ?? [] where !listed.contains(restorable.id) {
                guard
                    let (window, otherDesktop) = offscreenSwitchWindow(
                        pid: restorable.pid, id: restorable.id, frame: restorable.frame, scope: scope,
                        belongsToInactiveSpace: onOtherDesktop(restorable.id), includesFrame: includesFrame
                    )
                else { continue }
                listed.insert(restorable.id)
                resolved.append((window, true, otherDesktop))
            }
        }

        var applications: [pid_t: (app: NSRunningApplication, launchedAt: Date, kernelLaunch: Date?, hidden: Bool)] = [:]
        var eligible: [WindowIdentity: (Window, Bool)] = [:]
        var otherDesktops: Set<WindowIdentity> = []
        var hiddenOrMinimized: Set<WindowIdentity> = []
        var available: [WindowIdentity] = []
        for (window, verified, otherDesktop) in resolved {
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
            if !verified {
                guard otherDesktop, app.activationPolicy == .regular,
                    includesUnverifiedOtherDesktopWindow(appHidden: hidden, orderedIn: desktops?.isWindowOrderedIn(window.id))
                else { continue }
            }
            let minimized = snapshots[window.pid]?.listed[window.id] == true
            eligible[identity] = (window, minimized)
            if otherDesktop { otherDesktops.insert(identity) }
            if hidden || minimized { hiddenOrMinimized.insert(identity) }
            available.append(identity)
        }

        timing?.mark("resolve_windows")
        var presentation: [pid_t: (name: String, icon: NSImage?)] = [:]
        let candidates: [SwitchCandidate] = orderedSwitchWindows(
            available, focused: focused, recent: recent,
            otherDesktops: otherDesktops, hiddenOrMinimized: hiddenOrMinimized
        )
        .compactMap { identity in
            guard let (window, minimized) = eligible[identity], let (app, _, kernelLaunch, hidden) = applications[identity.pid] else {
                return nil
            }
            let (name, icon) = presentation[identity.pid] ?? (app.localizedName ?? "Window", app.icon)
            presentation[identity.pid] = (name, icon)
            let title = (snapshots[window.pid]?.titles[window.id] ?? window.title)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return SwitchCandidate(
                identity: identity, title: title.flatMap { $0.isEmpty ? nil : $0 } ?? name,
                applicationName: name, icon: icon, size: window.frame.size, wasFocused: identity == focused,
                otherDesktop: otherDesktops.contains(identity),
                inactiveDesktopNumber: desktopNumbers[window.id], minimized: minimized,
                hidden: hidden,
                application: app, kernelLaunch: kernelLaunch
            )
        }
        timing?.mark("decorate_windows")
        return candidates
    }
}
