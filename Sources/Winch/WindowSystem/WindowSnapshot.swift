import AppKit
import ScreenCaptureKit

// CALayer uses one radius for all corners. Keep square windows square.
func snapshotCornerRadius(_ radii: [Double]?) -> CGFloat {
    guard let radii, radii.count == 4, let radius = radii.first,
        radius.isFinite, radius >= 0, radii.allSatisfy({ $0 == radius })
    else { return 16 }
    return CGFloat(radius)
}

private func windowCornerRadii(_ id: CGWindowID) -> [Double]? {
    guard let skyLight = SkyLight() else { return nil }
    defer { withExtendedLifetime(skyLight) {} }

    typealias Query = @convention(c) (Int32, CFArray, Int32) -> Unmanaged<CFTypeRef>?
    typealias CopyWindows = @convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?
    typealias ReadRadii = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    guard let connection = skyLight.symbol("SLSMainConnectionID", SkyLight.Connection.self),
        let query = skyLight.symbol("SLSWindowQueryWindows", Query.self),
        let windows = skyLight.symbol("SLSWindowQueryResultCopyWindows", CopyWindows.self),
        let advance = skyLight.symbol("SLSWindowIteratorAdvance", (@convention(c) (CFTypeRef) -> Bool).self),
        let radii = skyLight.symbol("SLSWindowIteratorGetResolvedCornerRadii", ReadRadii.self),
        let result = query(connection(), [id] as CFArray, 1)?.takeRetainedValue(),
        let iterator = windows(result)?.takeRetainedValue(), advance(iterator)
    else { return nil }
    return radii(iterator)?.takeRetainedValue() as? [Double]
}

@MainActor
struct WindowSnapshot {
    private let bounds: CGRect
    private let capture: Task<CGImage?, Never>

    init?(bounds: CGRect) {
        guard !bounds.isEmpty else { return nil }
        self.bounds = bounds
        // Initialise the WindowServer connection before ScreenCaptureKit queries displays.
        _ = CGMainDisplayID()
        capture = Task.detached(priority: .userInitiated) {
            guard CGPreflightScreenCaptureAccess(), !Task.isCancelled else { return nil }
            // Capture composited pixels, including translucent backgrounds and the inner border.
            let config = SCScreenshotConfiguration()
            config.showsCursor = false
            config.ignoreShadows = false
            return try? await SCScreenshotManager.captureScreenshot(rect: bounds, configuration: config).sdrImage
        }
    }

    func show(over target: WindowIdentity, acrossSpaces: Bool = false) -> NSPanel? {
        defer { capture.cancel() }
        _ = NSApplication.shared
        guard let primary = NSScreen.screens.first else { return nil }
        var frame = bounds
        frame.origin.y = primary.frame.maxY - bounds.maxY
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.level = .floating
        if acrossSpaces { panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle] }
        let view = NSImageView(frame: CGRect(origin: .zero, size: bounds.size))
        // Clip the backdrop caught in the corners of the rectangular screen capture.
        view.wantsLayer = true
        view.layer?.cornerCurve = .continuous
        view.layer?.cornerRadius = snapshotCornerRadius(windowCornerRadii(target.id))
        view.layer?.masksToBounds = true
        panel.contentView = view

        // Capture runs alongside panel setup. Never hold the window lock indefinitely for it.
        var image: CGImage?
        var finished = false
        Task { @MainActor in
            image = await capture.value
            finished = true
        }
        let captureTimeout: Duration = .milliseconds(250)
        let capturePollInterval: TimeInterval = 0.001
        guard confirmAccessibilityChange(timeout: captureTimeout, interval: capturePollInterval, processEvents: true, { finished }),
            let image, let desktop = Desktop(), desktop.focusedWindowIdentity == target
        else { return nil }

        // Recheck the frame using the same source that supplied the capture bounds.
        let current = acrossSpaces ? desktop.focusedWindow?.frame : desktop.onScreenFrame(of: target)
        guard current == bounds else { return nil }

        view.image = NSImage(cgImage: image, size: bounds.size)
        panel.orderFrontRegardless()
        panel.display()
        // The next Accessibility call can block the main thread through the entire animation.
        CATransaction.flush()
        return panel
    }
}

extension Desktop {
    fileprivate func onScreenFrame(of target: WindowIdentity) -> CGRect? {
        visibleWindows().first { $0.id == target.id && $0.pid == target.pid }?.frame
    }

    func showZenOverlay(over target: WindowIdentity) -> NSPanel? {
        guard let bounds = onScreenFrame(of: target) else { return nil }
        return WindowSnapshot(bounds: bounds)?.show(over: target)
    }

    func dismissZenOverlay(_ panel: NSPanel) {
        let fadeDuration: TimeInterval = 0.08
        let fadeStepInterval: TimeInterval = 0.008
        let start = CACurrentMediaTime()
        while panel.alphaValue > 0 {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: fadeStepInterval))
            panel.alphaValue = max(0, 1 - (CACurrentMediaTime() - start) / fadeDuration)
        }
        panel.orderOut(nil)
    }
}
