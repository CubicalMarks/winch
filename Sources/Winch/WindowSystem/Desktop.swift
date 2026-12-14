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

    var pointerLocation: CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }

    func findWindow(_ target: Window) -> AccessibleWindow? {
        let app = AXUIElementCreateApplication(target.pid)
        guard let windows: [AXUIElement] = accessibilityAttribute(app, kAXWindowsAttribute) else {
            return nil
        }

        return windows.lazy.map(AccessibleWindow.init).first { $0.id == target.id }
    }

    func focus(_ window: AccessibleWindow, for candidate: Window) {
        if candidate.pid != activeApplication.processIdentifier {
            NSRunningApplication(processIdentifier: candidate.pid)?.activate(options: [])
        }
        window.raiseAndFocus()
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

    func visibleDisplayBounds(for frame: CGRect) -> CGRect? {
        let screens = NSScreen.screens.compactMap { screen -> (bounds: CGRect, screen: NSScreen)? in
            let key = NSDeviceDescriptionKey("NSScreenNumber")
            guard let number = screen.deviceDescription[key] as? NSNumber else { return nil }
            return (CGDisplayBounds(number.uint32Value), screen)
        }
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
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return [] }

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

    func withoutEnhancedUI(_ update: (Bool) -> Bool) -> Bool {
        // Enhanced UI can animate each write and interrupt the previous one.
        let enhancedUI = "AXEnhancedUserInterface"
        let wasEnhanced: Bool = accessibilityAttribute(accessibleApplication, enhancedUI) ?? false
        let suspended = wasEnhanced
            && AXUIElementSetAttributeValue(accessibleApplication, enhancedUI as CFString, kCFBooleanFalse) == .success
        defer {
            if suspended {
                AXUIElementSetAttributeValue(accessibleApplication, enhancedUI as CFString, kCFBooleanTrue)
            }
        }

        return update(suspended)
    }
}
