import AppKit
import CoreGraphics

private let zenApplicationVisibilityTimeout: Duration = .milliseconds(300)
private let zenWindowRestoreTimeout: Duration = .milliseconds(250)
private let zenFocusRestoreTimeout: Duration = .milliseconds(350)
private let zenOrderRestoreBudget: Duration = .milliseconds(150)
private let zenOrderSettleTimeout: Duration = .milliseconds(35)
private let zenOrderSampleInterval: TimeInterval = 0.01
private let maximumZenOrderedWindows = 64

extension NSRunningApplication {
    func requestHidden(_ hidden: Bool, pendingHideThrough: Date? = nil) -> ZenChangeResult {
        setZenApplicationHidden(
            hidden, pendingHideThrough: pendingHideThrough, isHidden: { isHidden }, isTerminated: { isTerminated },
            request: { hidden ? hide() : unhide() })
    }
}

func setZenApplicationHidden(
    _ hidden: Bool, pendingHideThrough: Date? = nil,
    isHidden: () -> Bool, isTerminated: () -> Bool, request: () -> Bool
) -> ZenChangeResult {
    guard !isTerminated() else { return .unavailable }
    if isHidden() == hidden {
        guard !hidden, let pendingHideThrough else { return .unavailable }
        let resolved = ZenRestoreRecord.waitForPendingChange(through: pendingHideThrough) {
            isTerminated() || isHidden()
        }
        if isTerminated() { return .unavailable }
        // The deadline bounds how long this invocation waits. The hide can still arrive later.
        guard resolved else { return .failed }
    }
    // AppKit can report failure before the requested visibility change arrives.
    _ = request()
    let observed = confirmAccessibilityChange(timeout: zenApplicationVisibilityTimeout, processEvents: true) {
        isTerminated() || isHidden() == hidden
    }
    if isTerminated() { return .unavailable }
    return observed ? .changed : .failed
}

struct ZenWindowSnapshot<T> {
    private(set) var byID: [CGWindowID: T] = [:]
    private(set) var hasUnreadableIDs = false

    init(_ windows: [T], id: (T) -> CGWindowID?) {
        for window in windows {
            guard let identifier = id(window) else {
                hasUnreadableIDs = true
                continue
            }
            if identifier != kCGNullWindowID && byID[identifier] == nil { byID[identifier] = window }
        }
    }

    subscript(id: CGWindowID) -> T? { byID[id] }
}

func zenWindowLookup(
    read: @escaping (CGWindowListOption, CGWindowID) -> [[String: Any]]? = {
        CGWindowListCopyWindowInfo($0, $1) as? [[String: Any]]
    }
) -> (CGWindowID) -> Bool? {
    // A single-window query can omit minimized windows. Share one full list per restore.
    lazy var ids: Set<CGWindowID>? = {
        guard let list = read(.optionAll, kCGNullWindowID) else { return nil }
        var result = Set<CGWindowID>()
        for info in list {
            guard let id = info[kCGWindowNumber as String] as? CGWindowID else { return nil }
            result.insert(id)
        }
        return result
    }()
    return { ids?.contains($0) }
}

func restoreZenWindow<T>(
    _ id: CGWindowID, in windows: ZenWindowSnapshot<T>?, pendingThrough: Date? = nil,
    windowExists: (CGWindowID) -> Bool? = { _ in nil },
    isMinimized: (T) -> Bool?, restore: (T) -> Void
) -> ZenChangeResult {
    guard let windows else { return .failed }
    guard let window = windows[id] else {
        // An unrelated element without a window ID can outlive the window being restored.
        if windows.hasUnreadableIDs && windowExists(id) != false { return .failed }
        return .unavailable
    }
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

func zenFocus(
    onScreen windows: [Window], focused: WindowIdentity?, pointer: CGPoint, displays: [CGRect],
    focus: (Window) -> WindowIdentity?
) -> WindowIdentity? {
    if let focused, windows.contains(where: { $0.id == focused.id && $0.pid == focused.pid }) { return focused }

    let candidates = frontmostCandidates(
        in: windows.filter { $0.frame.isNavigationSize }, from: CGRect(origin: pointer, size: .zero), displays: displays)
    for candidate in candidates {
        if let identity = focus(candidate) { return identity }
    }
    return nil
}

func zenTargets(
    onScreen windows: [Window], focused: WindowIdentity, separateSpaces: Bool, displays: [CGRect]
) -> (applications: [pid_t], siblingWindows: [CGWindowID], frontToBack: [Window])? {
    guard let active = windows.first(where: { $0.id == focused.id && $0.pid == focused.pid }) else { return nil }
    let display = displayIndex(for: active.frame, in: displays)
    if separateSpaces && display == nil { return nil }

    var applications: [pid_t] = []
    var siblingWindows: [CGWindowID] = []
    var seenApps: Set<pid_t> = []
    let frontToBack = windows.filter { !separateSpaces || displayIndex(for: $0.frame, in: displays) == display }
    for window in frontToBack {
        if window.pid == focused.pid {
            if window.id != focused.id { siblingWindows.append(window.id) }
        } else if seenApps.insert(window.pid).inserted {
            applications.append(window.pid)
        }
    }
    // Hide from the back so removing a front window doesn't briefly reveal another app.
    return (applications.reversed(), siblingWindows, frontToBack)
}

extension Desktop {
    package func toggleZen() throws(WinchError) {
        try Self.withWindowLock { () throws(WinchError) in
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

            let displays = activeDisplayBounds()
            let visible = visibleWindows()
            let current = focusedWindowIdentity
            let selected = zenFocus(onScreen: visible, focused: current, pointer: pointerLocation ?? .zero, displays: displays) {
                candidate in
                guard let identity = identity(for: candidate), let window = findWindow(candidate),
                    focus(window, for: candidate.pid, visibleTarget: identity)
                else { return nil }
                return identity
            }
            // Activating another app can change which windows are visible and their order.
            guard let focused = selected,
                let targets = zenTargets(
                    onScreen: focused == current ? visible : visibleWindows(), focused: focused,
                    separateSpaces: NSScreen.screensHaveSeparateSpaces, displays: displays
                )
            else { throw WinchError("No focused window on the current Space for Zen.") }

            let windows: ZenWindowSnapshot<AccessibleWindow>
            if targets.siblingWindows.isEmpty {
                windows = ZenWindowSnapshot([], id: \.id)
            } else {
                guard let readable = readZenWindows(for: focused.pid) else {
                    throw WinchError("Zen could not read the focused app’s windows.")
                }
                windows = readable
            }
            var launchDates = [focused.pid: focused.launchedAt]
            let applications = targets.applications.compactMap { pid -> ZenChange? in
                guard let app = NSRunningApplication(processIdentifier: pid), !app.isHidden,
                    app.activationPolicy != .prohibited, let launchedAt = app.windowIdentityLaunchDate
                else { return nil }
                launchDates[pid] = launchedAt
                return .hideApplication(pid: pid, launchedAt: launchedAt)
            }
            let siblings = targets.siblingWindows.compactMap { id -> ZenChange? in
                guard windows[id]?.minimizedState == false else { return nil }
                return .minimizeWindow(WindowIdentity(pid: focused.pid, id: id, launchedAt: focused.launchedAt))
            }
            let originalOrder = targets.frontToBack.lazy.compactMap { window -> WindowIdentity? in
                guard let launchedAt = launchDates[window.pid] else { return nil }
                return WindowIdentity(pid: window.pid, id: window.id, launchedAt: launchedAt)
            }
            let windowOrder = ZenWindowOrder(frontToBack: Array(originalOrder.prefix(maximumZenOrderedWindows)))
            try record.enter(
                applications + siblings, windowOrder: windowOrder,
                apply: { change in
                    switch change {
                    case .hideApplication(let pid, let launchedAt):
                        guard let app = zenApplication(pid, launchedAt: launchedAt) else { return .unavailable }
                        return app.requestHidden(true)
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
        let windowOrder = record.windowOrder
        // A Zen session minimizes windows in only one application.
        let minimizedApp = record.entries.lazy.compactMap { entry -> WindowIdentity? in
            if case .minimizeWindow(let identity) = entry.change { return identity }
            return nil
        }.first
        let windows = minimizedApp.flatMap { identity in
            zenApplication(identity.pid, launchedAt: identity.launchedAt) == nil ? nil : readZenWindows(for: identity.pid)
        }

        let overlay = minimizedApp == nil ? nil : focusBeforeRestore.flatMap { showZenOverlay(over: $0) }
        defer { if let overlay { dismissZenOverlay(overlay) } }

        let windowExists = zenWindowLookup()
        var restored: Set<ZenChange> = []
        try completeZenRestore(
            { () throws(WinchError) in
                try record.leave(
                    restore: { entry in
                        let result = restoreZenVisibility(entry, windows: windows, windowExists: windowExists)
                        if result == .changed { restored.insert(entry.change) }
                        return result
                    }, checkpoint: checkpoint)
            },
            preserveFocus: {
                let focused = restoreZenFocus(focusBeforeRestore)
                if let windowOrder, restoreZenOrder(windowOrder, after: restored, keepingFocusOn: focusBeforeRestore) {
                    return restoreZenFocus(focusBeforeRestore)
                }
                return focused
            })
    }

    private func restoreZenVisibility(
        _ entry: ZenRestoreRecord.Entry, windows: ZenWindowSnapshot<AccessibleWindow>?, windowExists: (CGWindowID) -> Bool?
    ) -> ZenChangeResult {
        switch entry.change {
        case .hideApplication(let pid, let launchedAt):
            guard let app = zenApplication(pid, launchedAt: launchedAt) else { return .unavailable }
            return app.requestHidden(false, pendingHideThrough: entry.pendingThrough)
        case .minimizeWindow(let identity):
            guard zenApplication(identity.pid, launchedAt: identity.launchedAt) != nil else { return .unavailable }
            return restoreZenWindow(
                identity.id, in: windows, pendingThrough: entry.pendingThrough, windowExists: windowExists,
                isMinimized: { $0.minimizedState }, restore: { _ = $0.restore() })
        }
    }

    private func restoreZenFocus(_ identity: WindowIdentity?) -> Bool? {
        guard let identity, let original = focusedWindow,
            zenApplication(identity.pid, launchedAt: identity.launchedAt) != nil
        else { return nil }

        let window: AccessibleWindow
        if original.id == identity.id {
            window = original
        } else {
            guard let available = readZenWindows(for: identity.pid) else { return false }
            guard let match = available[identity.id] else { return available.hasUnreadableIDs ? false : nil }
            window = match
        }
        return focus(window, for: identity.pid, timeout: zenFocusRestoreTimeout, visibleTarget: identity)
    }

    private func restoreZenOrder(
        _ order: ZenWindowOrder, after restored: Set<ZenChange>, keepingFocusOn focused: WindowIdentity?
    ) -> Bool {
        let snapshot = Dictionary(order.frontToBack.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let applications = Dictionary(order.frontToBack.map { ($0.pid, $0.launchedAt) }, uniquingKeysWith: { first, _ in first })
        let livePIDs = Set(applications.compactMap { pid, launch in zenApplication(pid, launchedAt: launch) == nil ? nil : pid })
        let budget = AccessibilityReadBudget(duration: zenOrderRestoreBudget)

        func readOrder() -> [WindowIdentity] {
            visibleWindows().compactMap { window in
                guard let identity = snapshot[window.id], identity.pid == window.pid, livePIDs.contains(window.pid) else { return nil }
                return identity
            }
        }

        func settledOrder(after before: [WindowIdentity]? = nil, expecting expected: Set<WindowIdentity> = []) -> [WindowIdentity] {
            var previous: [WindowIdentity]?
            var current: [WindowIdentity] = []
            _ = confirmAccessibilityChange(timeout: zenOrderSettleTimeout, interval: zenOrderSampleInterval, processEvents: true) {
                current = readOrder()
                let stable = current != before && current == previous && expected.isSubset(of: current)
                previous = current
                return stable || budget.isExpired
            }
            return current
        }

        let current = readOrder()
        guard !current.isEmpty else { return false }
        let expected: Set<WindowIdentity>
        if let focused, current.contains(focused) {
            expected = Set(
                order.frontToBack.filter { identity in
                    restored.contains(.hideApplication(pid: identity.pid, launchedAt: identity.launchedAt))
                        || restored.contains(.minimizeWindow(identity))
                })
        } else {
            expected = []
        }

        var windows: [pid_t: [CGWindowID: AccessibleWindow]] = [:]
        return order.restore(
            from: restored.isEmpty ? current : settledOrder(expecting: expected),
            keepingFocusOn: focused,
            withinBudget: { !budget.isExpired },
            raise: { identity in
                if windows[identity.pid] == nil {
                    windows[identity.pid] = readZenWindows(for: identity.pid, budget: budget)?.byID ?? [:]
                }
                windows[identity.pid]?[identity.id]?.raise()
            },
            observe: { settledOrder(after: $0) })
    }

    private func readZenWindows(
        for pid: pid_t, budget: AccessibilityReadBudget? = nil
    ) -> ZenWindowSnapshot<AccessibleWindow>? {
        readAccessibleWindows(for: pid, budget: budget).map { ZenWindowSnapshot($0, id: \.id) }
    }

    private func zenApplication(_ pid: pid_t, launchedAt: Date) -> NSRunningApplication? {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
            app.windowIdentityLaunchDate == launchedAt
        else { return nil }
        return app
    }
}
