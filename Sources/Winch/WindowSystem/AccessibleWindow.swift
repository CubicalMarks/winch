import ApplicationServices
import CoreGraphics
import Foundation

func accessibilityAttribute<T>(_ element: AXUIElement, _ name: String) -> T? {
    var value: CFTypeRef?
    guard
        AXUIElementCopyAttributeValue(
            element, name as CFString, &value
        ) == .success
    else { return nil }

    return value as? T
}

@_silgen_name("_AXUIElementGetWindow")
private func axUIElementGetWindow(
    _ element: AXUIElement,
    _ identifier: UnsafeMutablePointer<CGWindowID>
) -> AXError

struct AccessibleWindow {
    private let element: AXUIElement

    init(_ element: AXUIElement) {
        self.element = element
    }

    var frame: CGRect? {
        guard let value: AXValue = accessibilityAttribute(element, kAXPositionAttribute),
            let size
        else { return nil }

        var position = CGPoint.zero
        guard AXValueGetValue(value, .cgPoint, &position) else { return nil }
        return CGRect(origin: position, size: size)
    }

    func frameAfterUpdate(from original: CGRect, timeout: Duration) -> CGRect? {
        var applied: CGRect?
        _ = confirmAccessibilityChange(timeout: timeout) {
            guard let frame else { return false }
            applied = frame
            return frame != original
        }
        return applied
    }

    var size: CGSize? {
        guard let value: AXValue = accessibilityAttribute(element, kAXSizeAttribute) else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value, .cgSize, &size) ? size : nil
    }

    var id: CGWindowID? {
        var id: CGWindowID = 0
        return axUIElementGetWindow(element, &id) == .success ? id : nil
    }

    var title: String? { accessibilityAttribute(element, kAXTitleAttribute) }
    var isMinimized: Bool { accessibilityAttribute(element, kAXMinimizedAttribute) ?? false }

    func restore() -> Bool {
        AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success
    }

    var canMove: Bool { isSettable(kAXPositionAttribute) }
    var canResize: Bool { isSettable(kAXSizeAttribute) }

    func matches(_ other: AccessibleWindow) -> Bool {
        CFEqual(element, other.element)
    }

    private func isSettable(_ name: String) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, name as CFString, &settable) == .success
            && settable.boolValue
    }

    func setSize(_ size: CGSize) -> Bool {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value) == .success
    }

    func setPosition(_ origin: CGPoint) -> Bool {
        var origin = origin
        guard let value = AXValueCreate(.cgPoint, &origin) else { return false }
        return AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value) == .success
    }

    func setFrame(_ frame: CGRect, from original: CGRect) -> Bool {
        let name = "AXFrame"
        guard isSettable(name), let current: AXValue = accessibilityAttribute(element, name) else {
            return false
        }

        var reported = CGRect.zero
        guard AXValueGetValue(current, .cgRect, &reported), reported == original else { return false }

        var frame = frame
        guard let value = AXValueCreate(.cgRect, &frame) else { return false }
        return AXUIElementSetAttributeValue(element, name as CFString, value) == .success
    }

    func raise() {
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
    }

    func makeMain() {
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
    }

    func requestFocus() {
        AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    }
}

func confirmAccessibilityChange(
    timeout: Duration = .milliseconds(20),
    interval: TimeInterval = 0.005,
    processEvents: Bool = false,
    _ isApplied: () -> Bool
) -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while !isApplied() {
        if clock.now >= deadline { return false }
        if processEvents {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: interval))
        } else {
            Thread.sleep(forTimeInterval: interval)
        }
    }
    return true
}
