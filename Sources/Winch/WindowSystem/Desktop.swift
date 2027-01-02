import AppKit
import ApplicationServices
import CoreGraphics
import Darwin

package struct Window: Sendable {
    package let pid: pid_t
    package let frame: CGRect
    package let id: CGWindowID
    package let title: String?

    package init(pid: pid_t, frame: CGRect, id: CGWindowID, title: String? = nil) {
        self.pid = pid
        self.frame = frame
        self.id = id
        self.title = title
    }

    init?(info: [String: Any], forNavigation: Bool = false) {
        guard
            info[kCGWindowLayer as String] as? Int == 0,
            let pid = info[kCGWindowOwnerPID as String] as? pid_t,
            let id = info[kCGWindowNumber as String] as? CGWindowID,
            let bounds = info[kCGWindowBounds as String] as? NSDictionary,
            let rect = CGRect(dictionaryRepresentation: bounds), !rect.isEmpty
        else { return nil }

        if forNavigation && !rect.isNavigationSize { return nil }
        self.init(pid: pid, frame: rect, id: id, title: info[kCGWindowName as String] as? String)
    }
}

extension CGRect {
    package var isNavigationSize: Bool {
        let cutoffPoints: CGFloat = 50
        return width > cutoffPoints && height > cutoffPoints
    }
}

extension NSRunningApplication {
    package var windowIdentityLaunchDate: Date? {
        launchDate ?? processLaunchDate(for: processIdentifier)
    }
}

package func processLaunchDate(for pid: pid_t) -> Date? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_start_tvsec > 0 else { return nil }
    return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000)
}

extension WindowIdentity {
    @MainActor
    package func owner() throws(WinchError) -> NSRunningApplication {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { throw .windowGone }
        guard let launch = app.windowIdentityLaunchDate else { throw WinchError("Window unavailable.") }
        guard launch == launchedAt else { throw .windowGone }
        return app
    }

    @MainActor
    package var isOpen: Bool {
        guard (try? owner()) != nil else { return false }
        // WindowServer can retain closed windows and omit minimized ones.
        let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]]
        if let info = list?.first, info[kCGWindowOwnerPID as String] as? pid_t == pid,
            info[kCGWindowIsOnscreen as String] as? Bool == true
        {
            return true
        }
        let budget = AccessibilityReadBudget(duration: .milliseconds(25))
        return Desktop.readAccessibleWindows(for: pid, budget: budget)?.contains { $0.id == id } == true
    }

    enum MissingWindow {
        case gone, offscreen, unknown
    }

    // Finder includes an AXScrollArea without a window ID even after its last window closes.
    func missingWindow(serverWindows: [[String: Any]]?, unidentifiedRoles: [String?]?) -> MissingWindow {
        guard let serverWindows else { return .unknown }
        let complete = unidentifiedRoles?.allSatisfy { $0 == kAXScrollAreaRole } == true
        guard let info = serverWindows.first else { return complete ? .gone : .unknown }
        guard let owner = info[kCGWindowOwnerPID as String] as? pid_t else { return .unknown }
        guard owner == pid else { return .gone }
        // WindowServer can retain the ID briefly after close. Skip it without forgetting it.
        if complete, info[kCGWindowIsOnscreen as String] as? Bool != true { return .offscreen }
        return .unknown
    }
}

@MainActor
package struct Desktop {
    private let activeApplication: NSRunningApplication
    private let accessibleApplication: AXUIElement
    package let focusedWindow: AccessibleWindow?
    package var motion: WindowMotion = .instant

    private(set) var selection: (app: NSRunningApplication, window: AccessibleWindow?, identity: WindowIdentity)?
    var targetApplication: NSRunningApplication { selection?.app ?? activeApplication }
    var targetWindow: AccessibleWindow? { if let selection { selection.window } else { focusedWindow } }
    package var targetIdentity: WindowIdentity? { selection?.identity ?? focusedWindowIdentity }

    package func targeting(_ identity: WindowIdentity) throws(WinchError) -> Desktop {
        try targeting(identity, budget: nil)
    }

    func targeting(_ identity: WindowIdentity, budget: AccessibilityReadBudget?) throws(WinchError) -> Desktop {
        let app = try identity.owner()
        let windows = readAccessibleWindows(for: identity.pid, budget: budget)
        var unidentifiedRoles: [String?] = []
        let window = windows?.first {
            guard let id = $0.id else {
                unidentifiedRoles.append($0.role)
                return false
            }
            return id == identity.id
        }
        if window == nil {
            let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, identity.id) as? [[String: Any]]
            let missing = identity.missingWindow(serverWindows: list, unidentifiedRoles: windows == nil ? nil : unidentifiedRoles)
            if missing == .gone { throw .windowGone }
            guard let spaces = Spaces(), spaces.isWindowOnInactiveDesktop(identity.id),
                app.activationPolicy == .regular, serverWindow(identity) != nil
            else {
                if app.isHidden || missing == .offscreen { throw .windowNotShown }
                throw WinchError("Window unavailable.")
            }
            if !app.isHidden, spaces.isWindowOrderedIn(identity.id) == false { throw .windowNotShown }
        }
        var copy = self
        copy.selection = (app, window, identity)
        return copy
    }

    func serverWindow(_ identity: WindowIdentity) -> Window? {
        allWindows().first { $0.id == identity.id && $0.pid == identity.pid }
    }

    func targetIsCurrent(_ identity: WindowIdentity) -> Bool {
        guard let selection else { return Desktop()?.focusedWindowIdentity == identity }
        guard selection.identity == identity, !selection.app.isTerminated else { return false }
        if let window = selection.window { return window.id == identity.id }
        return serverWindow(identity) != nil
    }

    package init?(budget: AccessibilityReadBudget? = nil) {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        activeApplication = app
        accessibleApplication = AXUIElementCreateApplication(app.processIdentifier)

        let focused: AXUIElement? = accessibilityAttribute(accessibleApplication, kAXFocusedWindowAttribute, budget: budget)
        focusedWindow = focused.map { AccessibleWindow($0, budget: budget) }
    }

    package var focusedWindowIdentity: WindowIdentity? {
        guard let id = focusedWindow?.id, let launchedAt = activeApplication.windowIdentityLaunchDate else { return nil }
        return WindowIdentity(pid: activeApplication.processIdentifier, id: id, launchedAt: launchedAt)
    }

    package var pointerLocation: CGPoint? {
        CGEvent(source: nil)?.location
    }

    package func findWindow(_ target: Window) -> AccessibleWindow? {
        findWindow(id: target.id, pid: target.pid)
    }

    package func findWindow(id: CGWindowID, pid: pid_t) -> AccessibleWindow? {
        accessibleWindows(for: pid).first { $0.id == id }
    }

    package func accessibleWindows(for pid: pid_t, budget: AccessibilityReadBudget? = nil) -> [AccessibleWindow] {
        readAccessibleWindows(for: pid, budget: budget) ?? []
    }

    func readAccessibleWindows(for pid: pid_t, budget: AccessibilityReadBudget? = nil) -> [AccessibleWindow]? {
        Self.readAccessibleWindows(for: pid, budget: budget)
    }

    package nonisolated static func readAccessibleWindows(
        for pid: pid_t, budget: AccessibilityReadBudget?, retryCannotComplete: Bool = false
    ) -> [AccessibleWindow]? {
        let app = AXUIElementCreateApplication(pid)
        return readWindowList(budget: budget, retryCannotComplete: retryCannotComplete) { value in
            guard budget?.prepare(app) != false else { return .failure }
            return AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
        }
    }

    nonisolated static func readWindowList(
        budget: AccessibilityReadBudget?, retryCannotComplete: Bool, copy: (inout CFTypeRef?) -> AXError
    ) -> [AccessibleWindow]? {
        var value: CFTypeRef?
        var result = copy(&value)
        if retryCannotComplete && result == .cannotComplete {
            result = copy(&value)
        }
        return accessibleWindowList(result, value: value, budget: budget)
    }

    nonisolated static func accessibleWindowList(
        _ result: AXError, value: CFTypeRef?, budget: AccessibilityReadBudget? = nil
    ) -> [AccessibleWindow]? {
        switch result {
        case .success:
            return (value as? [AXUIElement])?.map { AccessibleWindow($0, budget: budget) }
        case .noValue:
            return []
        default:
            // An unsupported AXWindows attribute cannot confirm a close or a stale ID.
            return nil
        }
    }

    package func identity(for window: Window) -> WindowIdentity? {
        guard let launchedAt = NSRunningApplication(processIdentifier: window.pid)?.windowIdentityLaunchDate else { return nil }
        return WindowIdentity(pid: window.pid, id: window.id, launchedAt: launchedAt)
    }

    package static let directFocusTimeout: Duration = .milliseconds(300)

    package func focus(
        _ window: AccessibleWindow, for pid: pid_t, timeout: Duration = .milliseconds(20), visibleTarget: WindowIdentity? = nil
    ) -> Bool {
        let system = AXUIElementCreateSystemWide()
        let id = visibleTarget?.id ?? window.id

        func matchesFocusedWindow(in app: AXUIElement) -> Bool? {
            guard let element: AXUIElement = accessibilityAttribute(app, kAXFocusedWindowAttribute) else { return nil }
            let focused = AccessibleWindow(element)
            if window.matches(focused) { return true }
            guard let id, let focusedID = focused.id else { return nil }
            return focusedID == id
        }

        func isFocused() -> Bool {
            if let app: AXUIElement = accessibilityAttribute(system, kAXFocusedApplicationAttribute) {
                var focusedPID: pid_t = 0
                guard AXUIElementGetPid(app, &focusedPID) == .success, focusedPID == pid else { return false }
                if let matches = matchesFocusedWindow(in: app) { return matches }
            } else {
                // Some apps come forward without publishing a system-wide AX focus.
                guard visibleTarget != nil, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
                if let matches = matchesFocusedWindow(in: AXUIElementCreateApplication(pid)) { return matches }
            }
            guard let target = visibleTarget else { return false }
            return visibleWindows().first { $0.pid == target.pid }?.id == target.id
        }

        // A Space switch can leave the frontmost app out of sync with Accessibility focus.
        if pid == NSWorkspace.shared.frontmostApplication?.processIdentifier, isFocused() { return true }
        if let target = NSRunningApplication(processIdentifier: pid) {
            _ = NSApplication.shared
            target.activate(options: [])
            if isFocused() { return true }
        }

        window.raise()
        if isFocused() { return true }

        window.makeMain()
        if isFocused() { return true }

        window.requestFocus()
        // AppKit can complete the activation handoff on the main run loop.
        return confirmAccessibilityChange(timeout: timeout, processEvents: true, isFocused)
    }

    package func activeDisplayBounds() -> [CGRect] {
        Self.activeDisplayIDs().map(CGDisplayBounds)
    }

    static func activeDisplayIDs() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else {
            return []
        }

        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(UInt32(displays.count), &displays, &count) == .success else {
            return []
        }

        return Array(displays.prefix(Int(count)))
    }

    package func screenDisplays() -> [(bounds: CGRect, screen: NSScreen)] {
        Self.screensWithIDs().map { ($0.bounds, $0.screen) }
    }

    func visibleDisplayBounds(for frame: CGRect) -> CGRect? {
        let screens = screenDisplays()
        guard let index = displayIndex(for: frame, in: screens.map(\.bounds)) else { return nil }
        return Self.usableBounds(for: screens[index])
    }

    static func usableBounds(for display: (bounds: CGRect, screen: NSScreen)) -> CGRect {
        let (bounds, screen) = display
        let visible = screen.visibleFrame
        // AppKit places the screen origin at the bottom, while Accessibility puts it at the top.
        return CGRect(
            x: bounds.minX + (visible.minX - screen.frame.minX),
            y: bounds.minY + (screen.frame.maxY - visible.maxY),
            width: visible.width,
            height: visible.height
        )
    }

    package func moveToDisplay(_ destination: DisplayDestination) throws(WinchError) {
        var failed = false
        try withWindowFrame(missingWindow: "No focused window to move.") { (window, original, identity, history) throws(WinchError) in
            let (screens, index) = try destination.resolve(from: original, screens: Self.availableDisplays(), ids: Self.activeDisplayIDs())
            let displays = screens.map(\.bounds)
            guard let source = displayIndex(for: original, in: displays), !screens[source].usable.isEmpty else {
                throw WinchError("Could not locate the window’s display.")
            }
            guard let index, index != source else { return }
            let target = screens[index].usable
            guard !target.isEmpty, CGDisplayIsActive(screens[index].id) != 0 else {
                throw WinchError("Could not locate the destination display.")
            }
            let frame = scaledFrame(original, from: screens[source].usable, to: target)
            guard applyFrame(frame, from: original, to: window) else {
                throw WinchError("Could not move the window to the requested display.")
            }
            // Apps can enforce a minimum size. Verify the display, allowing size adjustments.
            var applied: CGRect?
            failed = !confirmAccessibilityChange(timeout: WindowFrameConfirmation.animatedTimeout) {
                guard let current = window.frame else { return false }
                applied = current
                return displayIndex(for: current, in: displays) == index
            }
            if let identity, let applied, applied != original {
                history.recordFrame(original, for: identity)
            }
        }
        if failed { throw WinchError("macOS did not confirm the requested display move.") }
    }

    package func visibleWindows(forNavigation: Bool = false) -> [Window] {
        Self.windowList(onScreenOnly: true, forNavigation: forNavigation)
    }

    package func allWindows(forNavigation: Bool = false) -> [Window] {
        Self.windowList(onScreenOnly: false, forNavigation: forNavigation)
    }

    package nonisolated static func windowList(onScreenOnly: Bool, forNavigation: Bool) -> [Window] {
        let options: CGWindowListOption = [onScreenOnly ? .optionOnScreenOnly : .optionAll, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { Window(info: $0, forNavigation: forNavigation) }
    }

    package func applyFrame(_ target: CGRect, from original: CGRect, to window: AccessibleWindow) -> Bool {
        guard target != original else { return true }
        let changesSize = target.size != original.size
        let changesPosition = target.origin != original.origin
        lazy var canMove = window.canMove
        lazy var canResize = window.canResize
        return writeFrames(from: original, to: target, on: window) { frame, _ in
            guard !changesSize || canResize, !changesPosition || canMove else { return false }
            // Move before expanding to make room, then reapply the origin after resizing.
            let expands = frame.width > original.width || frame.height > original.height
            if expands && changesPosition { _ = window.setPosition(frame.origin) }
            if changesSize && !window.setSize(frame.size) { return false }
            return (!changesPosition && !canMove) || window.setPosition(frame.origin)
        }
    }

    package func writeFrames(
        from original: CGRect, to target: CGRect, on window: AccessibleWindow, allowDirect: Bool = true,
        fallback: (CGRect, Bool) -> Bool
    ) -> Bool {
        let direct = allowDirect && window.canSetFrame(from: original)
        // Preserve the single-write fast path for ordinary commands.
        if direct && !motion.animated && window.setFrame(target) { return true }

        return withoutEnhancedUI { suspended in
            motion.apply(from: original, to: target, setFrame: direct && motion.animated ? window.setFrame : nil) { frame in
                if frame == original {
                    if target.size != original.size { _ = window.setSize(original.size) }
                    return window.setPosition(original.origin)
                }
                return fallback(frame, suspended)
            }
        }
    }

    package func withoutEnhancedUI(_ update: (Bool) -> Bool) -> Bool {
        // Enhanced UI can animate each write and interrupt the previous one.
        let accessibleApplication = selection.map { AXUIElementCreateApplication($0.identity.pid) } ?? self.accessibleApplication
        let enhancedUI = "AXEnhancedUserInterface"
        let wasEnhanced: Bool = accessibilityAttribute(accessibleApplication, enhancedUI) ?? false
        let suspended =
            wasEnhanced
            && AXUIElementSetAttributeValue(accessibleApplication, enhancedUI as CFString, kCFBooleanFalse) == .success
        defer {
            if suspended {
                AXUIElementSetAttributeValue(accessibleApplication, enhancedUI as CFString, kCFBooleanTrue)
            }
        }

        return update(suspended)
    }
}
