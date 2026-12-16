import AppKit
import ApplicationServices
import CoreGraphics
import Darwin

struct Window {
    let pid: pid_t
    let frame: CGRect
    let id: CGWindowID
    var title: String? = nil
}

extension NSRunningApplication {
    var windowIdentityLaunchDate: Date? {
        launchDate ?? processLaunchDate(for: processIdentifier)
    }
}

func processLaunchDate(for pid: pid_t) -> Date? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_start_tvsec > 0 else { return nil }
    return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000)
}

@MainActor
struct Desktop {
    private let activeApplication: NSRunningApplication
    private let accessibleApplication: AXUIElement
    let focusedWindow: AccessibleWindow?

    init?(budget: AccessibilityReadBudget? = nil) {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        activeApplication = app
        accessibleApplication = AXUIElementCreateApplication(app.processIdentifier)

        let focused: AXUIElement? = accessibilityAttribute(accessibleApplication, kAXFocusedWindowAttribute, budget: budget)
        focusedWindow = focused.map { AccessibleWindow($0, budget: budget) }
    }

    var focusedWindowIdentity: WindowIdentity? {
        guard let id = focusedWindow?.id, let launchedAt = activeApplication.windowIdentityLaunchDate else { return nil }
        return WindowIdentity(pid: activeApplication.processIdentifier, id: id, launchedAt: launchedAt)
    }

    func visibleWindow(matching identity: WindowIdentity) -> Window? {
        guard NSRunningApplication(processIdentifier: identity.pid)?.windowIdentityLaunchDate == identity.launchedAt else {
            return nil
        }
        return visibleWindows().first { $0.pid == identity.pid && $0.id == identity.id }
    }

    var pointerLocation: CGPoint? {
        CGEvent(source: nil)?.location
    }

    func findWindow(_ target: Window) -> AccessibleWindow? {
        findWindow(id: target.id, pid: target.pid)
    }

    func findWindow(id: CGWindowID, pid: pid_t) -> AccessibleWindow? {
        accessibleWindows(for: pid).first { $0.id == id }
    }

    func accessibleWindows(for pid: pid_t, budget: AccessibilityReadBudget? = nil) -> [AccessibleWindow] {
        let app = AXUIElementCreateApplication(pid)
        let windows: [AXUIElement] = accessibilityAttribute(app, kAXWindowsAttribute, budget: budget) ?? []
        return windows.map { AccessibleWindow($0, budget: budget) }
    }

    func identity(for window: Window) -> WindowIdentity? {
        guard let launchedAt = NSRunningApplication(processIdentifier: window.pid)?.windowIdentityLaunchDate else { return nil }
        return WindowIdentity(pid: window.pid, id: window.id, launchedAt: launchedAt)
    }

    func focus(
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

        if pid != NSWorkspace.shared.frontmostApplication?.processIdentifier {
            NSRunningApplication(processIdentifier: pid)?.activate(options: [])
        }
        if isFocused() { return true }

        window.raise()
        if isFocused() { return true }

        window.makeMain()
        if isFocused() { return true }

        window.requestFocus()
        // AppKit can complete the activation handoff on the main run loop.
        return confirmAccessibilityChange(timeout: timeout, processEvents: true, isFocused)
    }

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

    func activeDisplayBounds() -> [CGRect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else {
            return []
        }

        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(UInt32(displays.count), &displays, &count) == .success else {
            return []
        }

        return displays.prefix(Int(count)).map(CGDisplayBounds)
    }

    func screenDisplays() -> [(bounds: CGRect, screen: NSScreen)] {
        NSScreen.screens.compactMap { screen in
            let key = NSDeviceDescriptionKey("NSScreenNumber")
            guard let number = screen.deviceDescription[key] as? NSNumber else { return nil }
            return (CGDisplayBounds(number.uint32Value), screen)
        }
    }

    func visibleDisplayBounds(for frame: CGRect) -> CGRect? {
        let screens = screenDisplays()
        guard let index = displayIndex(for: frame, in: screens.map({ $0.bounds })) else {
            return nil
        }

        let (bounds, screen) = screens[index]
        let visible = screen.visibleFrame
        // AppKit places the screen origin at the bottom, while Accessibility puts it at the top.
        return CGRect(
            x: bounds.minX + (visible.minX - screen.frame.minX),
            y: bounds.minY + (screen.frame.maxY - visible.maxY),
            width: visible.width,
            height: visible.height
        )
    }

    func visibleWindows() -> [Window] {
        windowList(options: [.optionOnScreenOnly, .excludeDesktopElements])
    }

    func allWindows() -> [Window] {
        windowList(options: [.optionAll, .excludeDesktopElements])
    }

    private func windowList(options: CGWindowListOption) -> [Window] {
        guard
            let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]
        else { return [] }

        return list.compactMap { info in
            guard
                let layer = info[kCGWindowLayer as String] as? Int,
                layer == 0,
                let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                let id = info[kCGWindowNumber as String] as? CGWindowID,
                let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                let rect = CGRect(dictionaryRepresentation: bounds)
            else { return nil }

            guard rect.width > 50, rect.height > 50 else {
                return nil
            }

            return Window(pid: pid, frame: rect, id: id, title: info[kCGWindowName as String] as? String)
        }
    }

    func applyFrame(_ target: CGRect, from original: CGRect, to window: AccessibleWindow) -> Bool {
        guard target != original else { return true }
        if window.setFrame(target, from: original) { return true }

        let changesSize = target.size != original.size
        let changesPosition = target.origin != original.origin
        guard !changesSize || window.canResize, !changesPosition || window.canMove else {
            return false
        }

        return withoutEnhancedUI { _ in
            // Move before expanding to make room, then reapply the origin after resizing.
            let expands = target.width > original.width || target.height > original.height
            if expands && changesPosition { _ = window.setPosition(target.origin) }

            if !changesSize || window.setSize(target.size),
                (!changesPosition && !window.canMove) || window.setPosition(target.origin)
            {
                return true
            }

            if changesSize { _ = window.setSize(original.size) }
            if window.canMove { _ = window.setPosition(original.origin) }
            return false
        }
    }

    func withoutEnhancedUI(_ update: (Bool) -> Bool) -> Bool {
        // Enhanced UI can animate each write and interrupt the previous one.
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
