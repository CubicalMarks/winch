import AppKit
import ApplicationServices
import CoreGraphics

struct Window {
    let pid: pid_t
    let frame: CGRect
    let id: CGWindowID
}

@MainActor
struct Desktop {
    private let activeApplication: NSRunningApplication
    private let accessibleApplication: AXUIElement
    let focusedWindow: AccessibleWindow?

    init?() {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        activeApplication = app
        accessibleApplication = AXUIElementCreateApplication(app.processIdentifier)

        let focused: AXUIElement? = accessibilityAttribute(accessibleApplication, kAXFocusedWindowAttribute)
        focusedWindow = focused.map(AccessibleWindow.init)
    }

    var focusedWindowIdentity: WindowIdentity? {
        guard let id = focusedWindow?.id, let launchedAt = activeApplication.launchDate else { return nil }
        return WindowIdentity(pid: activeApplication.processIdentifier, id: id, launchedAt: launchedAt)
    }

    func visibleWindow(matching identity: WindowIdentity) -> Window? {
        guard NSRunningApplication(processIdentifier: identity.pid)?.launchDate == identity.launchedAt else {
            return nil
        }
        return visibleWindows().first { $0.pid == identity.pid && $0.id == identity.id }
    }

    var pointerLocation: CGPoint? {
        CGEvent(source: nil)?.location
    }

    func findWindow(_ target: Window) -> AccessibleWindow? {
        accessibleWindows(for: target.pid).first { $0.id == target.id }
    }

    func accessibleWindows(for pid: pid_t) -> [AccessibleWindow] {
        let app = AXUIElementCreateApplication(pid)
        let windows: [AXUIElement] = accessibilityAttribute(app, kAXWindowsAttribute) ?? []
        return windows.map(AccessibleWindow.init)
    }

    func identity(for window: Window) -> WindowIdentity? {
        guard let launchedAt = NSRunningApplication(processIdentifier: window.pid)?.launchDate else { return nil }
        return WindowIdentity(pid: window.pid, id: window.id, launchedAt: launchedAt)
    }

    func focus(_ window: AccessibleWindow, for candidate: Window, timeout: Duration = .milliseconds(20)) -> Bool {
        if candidate.pid != NSWorkspace.shared.frontmostApplication?.processIdentifier {
            NSRunningApplication(processIdentifier: candidate.pid)?.activate(options: [])
        }
        window.raiseAndFocus()
        let system = AXUIElementCreateSystemWide()
        return confirmAccessibilityChange(timeout: timeout) {
            guard let app: AXUIElement = accessibilityAttribute(system, kAXFocusedApplicationAttribute),
                let focused: AXUIElement = accessibilityAttribute(app, kAXFocusedWindowAttribute)
            else { return false }

            return window.matches(AccessibleWindow(focused))
        }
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
        guard
            let list = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements],
                kCGNullWindowID
            ) as? [[String: Any]]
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

            return Window(pid: pid, frame: rect, id: id)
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
