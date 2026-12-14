import AppKit
import ApplicationServices
import Darwin

@MainActor
private func windowDisplay(for frame: CGRect) -> (scale: CGFloat, visibleBounds: CGRect?) {
    let screens = NSScreen.screens.compactMap { screen -> (bounds: CGRect, screen: NSScreen)? in
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let number = screen.deviceDescription[key] as? NSNumber else { return nil }
        return (CGDisplayBounds(number.uint32Value), screen)
    }
    guard let index = displayIndex(for: frame, in: screens.map({ $0.bounds })) else {
        return (NSScreen.main?.backingScaleFactor ?? 1, nil)
    }

    let (bounds, screen) = screens[index]
    let visible = screen.visibleFrame
    // AppKit places the screen origin at the bottom, while Accessibility puts it at the top.
    let visibleBounds = CGRect(
        x: bounds.minX + (visible.minX - screen.frame.minX),
        y: bounds.minY + (screen.frame.maxY - visible.maxY),
        width: visible.width,
        height: visible.height
    )
    return (screen.backingScaleFactor, visibleBounds)
}

private func isSettable(_ name: String, on window: AXUIElement) -> Bool {
    var settable = DarwinBoolean(false)
    return AXUIElementIsAttributeSettable(window, name as CFString, &settable) == .success
        && settable.boolValue
}

private func setSize(_ size: CGSize, on window: AXUIElement) -> Bool {
    var size = size
    guard let value = AXValueCreate(.cgSize, &size) else { return false }
    return AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value) == .success
}

private func setPosition(_ origin: CGPoint, on window: AXUIElement) -> Bool {
    var origin = origin
    guard let value = AXValueCreate(.cgPoint, &origin) else { return false }
    return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) == .success
}

private func setFrame(_ frame: CGRect, from original: CGRect, on window: AXUIElement) -> Bool {
    let name = "AXFrame"
    guard isSettable(name, on: window),
          let current: AXValue = attribute(window, name)
    else { return false }

    var reported = CGRect.zero
    guard AXValueGetValue(current, .cgRect, &reported), reported == original else { return false }

    var frame = frame
    guard let value = AXValueCreate(.cgRect, &frame) else { return false }
    return AXUIElementSetAttributeValue(window, name as CFString, value) == .success
}

private func windowSize(_ window: AXUIElement) -> CGSize? {
    guard let value: AXValue = attribute(window, kAXSizeAttribute) else { return nil }
    var size = CGSize.zero
    return AXValueGetValue(value, .cgSize, &size) ? size : nil
}

private func applyResize(
    _ resize: WindowResize, from original: CGRect, to planned: CGRect,
    within bounds: CGRect?, on window: AXUIElement, in app: AXUIElement
) -> Bool {
    if setFrame(planned, from: original, on: window) { return true }
    guard isSettable(kAXSizeAttribute, on: window), isSettable(kAXPositionAttribute, on: window) else {
        return false
    }

    return withoutEnhancedUI(in: app) { suspended in
        // Make room before growing if the current origin would put the new size off-screen.
        var origin = original.origin
        if resize.operation == .increase, let bounds {
            let overflowsFromOriginal = resize.axis == .horizontal
                ? original.minX + planned.width > bounds.maxX
                : original.minY + planned.height > bounds.maxY
            if overflowsFromOriginal && planned.origin != original.origin {
                guard setPosition(planned.origin, on: window) else { return false }
                origin = planned.origin
            }
        }

        if setSize(planned.size, on: window) {
            let applied = windowSize(window) ?? planned.size
            // An animated app may still report its old size while applying the request.
            let result = applied == original.size && !suspended ? planned : resize.positionedFrame(
                from: original, applying: applied, within: bounds
            )
            if let result, result.origin == origin || setPosition(result.origin, on: window) {
                return true
            }
        }

        _ = setSize(original.size, on: window)
        _ = setPosition(original.origin, on: window)
        return false
    }
}

private func withoutEnhancedUI(in app: AXUIElement, _ update: (Bool) -> Bool) -> Bool {
    // Enhanced UI can animate each write and interrupt the previous one.
    let enhancedUI = "AXEnhancedUserInterface"
    let wasEnhanced: Bool = attribute(app, enhancedUI) ?? false
    let suspended = wasEnhanced
        && AXUIElementSetAttributeValue(app, enhancedUI as CFString, kCFBooleanFalse) == .success
    defer {
        if suspended {
            AXUIElementSetAttributeValue(app, enhancedUI as CFString, kCFBooleanTrue)
        }
    }

    return update(suspended)
}

func withWindowGeometryLock(_ update: () -> Void) {
    // Prevent interleaved size and position writes without queuing key repeats.
    let lockPath = (NSTemporaryDirectory() as NSString).appendingPathComponent("window-focus-resize.lock")
    let lock = open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
    guard lock >= 0 else { fail("Could not open the window geometry lock.") }
    defer { close(lock) }
    if flock(lock, LOCK_EX | LOCK_NB) != 0 {
        if errno == EWOULDBLOCK { return }
        fail("Could not acquire the window geometry lock.")
    }

    update()
}

@MainActor
func moveWindow(_ window: AXUIElement, using move: WindowMove, in app: AXUIElement) {
    guard let original = frame(window) else {
        fail("Could not read the focused window's bounds.")
    }
    guard isSettable(kAXPositionAttribute, on: window) else {
        fail("The focused window does not support moving.")
    }
    let position = move.position(from: original.origin, backingScale: windowDisplay(for: original).scale)
    guard withoutEnhancedUI(in: app, { _ in setPosition(position, on: window) }) else {
        fail("The focused window could not be moved as requested.")
    }
}

@MainActor
func resizeWindow(_ window: AXUIElement, using resize: WindowResize, in app: AXUIElement) {
    guard let original = frame(window) else {
        fail("Could not read the focused window's bounds.")
    }
    let (scale, bounds) = windowDisplay(for: original)
    guard let target = resize.targetSize(from: original.size, backingScale: scale, within: bounds) else {
        fail("The requested resize would result in an invalid window size.")
    }
    guard let planned = resize.positionedFrame(from: original, applying: target, within: bounds) else {
        fail("The focused window has no room to grow along this axis.")
    }
    guard applyResize(resize, from: original, to: planned, within: bounds, on: window, in: app) else {
        fail("The focused window could not be resized as requested.")
    }
}
