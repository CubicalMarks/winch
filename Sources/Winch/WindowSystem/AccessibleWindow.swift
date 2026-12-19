import ApplicationServices
import CoreGraphics
import Foundation

package struct AccessibilityReadBudget: Sendable {
    private let deadline: ContinuousClock.Instant

    package init(duration: Duration) {
        deadline = .now + duration
    }

    package var isExpired: Bool { ContinuousClock.now >= deadline }

    func prepare(_ element: AXUIElement) -> Bool {
        let remaining = ContinuousClock.now.duration(to: deadline)
        guard remaining > .zero else { return false }
        let time = min(remaining, .milliseconds(25)).components
        let seconds = Float(time.attoseconds) / 1e18
        return AXUIElementSetMessagingTimeout(element, seconds) == .success
    }
}

func accessibilityAttribute<T>(_ element: AXUIElement, _ name: String, budget: AccessibilityReadBudget? = nil) -> T? {
    guard budget?.prepare(element) != false else { return nil }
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

package struct AccessibleWindow {
    private let element: AXUIElement
    private let budget: AccessibilityReadBudget?

    init(_ element: AXUIElement, budget: AccessibilityReadBudget? = nil) {
        self.element = element
        self.budget = budget
    }

    package var frame: CGRect? {
        guard let value: AXValue = accessibilityAttribute(element, kAXPositionAttribute, budget: budget),
            let size
        else { return nil }

        var position = CGPoint.zero
        guard AXValueGetValue(value, .cgPoint, &position) else { return nil }
        return CGRect(origin: position, size: size)
    }

    package func frameAfterUpdate(from original: CGRect, timeout: Duration) -> CGRect? {
        var applied: CGRect?
        _ = confirmAccessibilityChange(timeout: timeout) {
            guard let frame else { return false }
            applied = frame
            return frame != original
        }
        return applied
    }

    package var size: CGSize? {
        guard let value: AXValue = accessibilityAttribute(element, kAXSizeAttribute, budget: budget) else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value, .cgSize, &size) ? size : nil
    }

    package var id: CGWindowID? {
        guard budget?.prepare(element) != false else { return nil }
        var id: CGWindowID = 0
        return axUIElementGetWindow(element, &id) == .success ? id : nil
    }

    package var title: String? { accessibilityAttribute(element, kAXTitleAttribute, budget: budget) }
    package var isMinimized: Bool { minimizedState ?? false }

    var minimizedState: Bool? { accessibilityAttribute(element, kAXMinimizedAttribute, budget: budget) }

    func minimize() -> Bool {
        AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success
    }

    package func restore() -> Bool {
        AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success
    }

    package var canMove: Bool { isSettable(kAXPositionAttribute) }
    package var canResize: Bool { isSettable(kAXSizeAttribute) }

    package func matches(_ other: AccessibleWindow) -> Bool {
        CFEqual(element, other.element)
    }

    struct WriteAccess {
        let status: AXError
        let settable: Bool

        var canWrite: Bool { status == .success && settable }
    }

    func writeAccess(_ name: String) -> WriteAccess {
        var settable = DarwinBoolean(false)
        let status = AXUIElementIsAttributeSettable(element, name as CFString, &settable)
        return WriteAccess(status: status, settable: settable.boolValue)
    }

    private func isSettable(_ name: String) -> Bool {
        writeAccess(name).canWrite
    }

    package func setSize(_ size: CGSize) -> Bool {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value) == .success
    }

    package func setPosition(_ origin: CGPoint) -> Bool {
        var origin = origin
        guard let value = AXValueCreate(.cgPoint, &origin) else { return false }
        return AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value) == .success
    }

    package func setFrame(_ frame: CGRect, from original: CGRect) -> Bool {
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
        guard budget?.prepare(element) != false else { return }
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
    }

    func makeMain() {
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
    }

    func requestFocus() {
        AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    }
}

package func confirmAccessibilityChange(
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
