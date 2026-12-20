import AppKit
import ScreenCaptureKit

// CALayer uses one radius for all corners. Keep square windows square.
func zenCornerRadius(_ radii: [Double]?) -> CGFloat {
    guard let radii, radii.count == 4, let radius = radii.first,
        radius.isFinite, radius >= 0, radii.allSatisfy({ $0 == radius })
    else { return 16 }
    return CGFloat(radius)
}

private func windowCornerRadii(_ id: CGWindowID) -> [Double]? {
    guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_LAZY | RTLD_LOCAL)
    else { return nil }
    defer { dlclose(library) }

    func symbol<T>(_ name: String, _ type: T.Type) -> T? {
        dlsym(library, name).map { unsafeBitCast($0, to: type) }
    }

    typealias Query = @convention(c) (Int32, CFArray, Int32) -> Unmanaged<CFTypeRef>?
    typealias CopyWindows = @convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?
    typealias ReadRadii = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    guard let connection = symbol("SLSMainConnectionID", (@convention(c) () -> Int32).self),
        let query = symbol("SLSWindowQueryWindows", Query.self),
        let windows = symbol("SLSWindowQueryResultCopyWindows", CopyWindows.self),
        let advance = symbol("SLSWindowIteratorAdvance", (@convention(c) (CFTypeRef) -> Bool).self),
        let radii = symbol("SLSWindowIteratorGetResolvedCornerRadii", ReadRadii.self),
        let result = query(connection(), [id] as CFArray, 1)?.takeRetainedValue(),
        let iterator = windows(result)?.takeRetainedValue(), advance(iterator)
    else { return nil }
    return radii(iterator)?.takeRetainedValue() as? [Double]
}

extension Desktop {
    func showZenOverlay(over target: WindowIdentity) -> NSPanel? {
        guard CGPreflightScreenCaptureAccess() else { return nil }
        // A fresh CLI process needs a WindowServer connection before capturing the screen.
        _ = NSApplication.shared

        func targetFrame() -> CGRect? {
            onScreenWindows(includeSmallWindows: true).first(where: {
                $0.id == target.id && $0.pid == target.pid
            })?.frame
        }
        guard let bounds = targetFrame() else { return nil }

        // Zen holds the session lock synchronously. Pump the main run loop only
        // while waiting for the snapshot, then fall back to a normal restore.
        var snapshot: CGImage?
        var finished = false
        let capture = Task { @MainActor in
            defer { finished = true }
            // Capture the composited pixels so translucent windows retain their original backdrop.
            let config = SCScreenshotConfiguration()
            config.showsCursor = false
            // ScreenCaptureKit strips the window's inner border along with its shadow.
            config.ignoreShadows = false
            snapshot = try? await SCScreenshotManager.captureScreenshot(rect: bounds, configuration: config).sdrImage
        }
        defer { capture.cancel() }
        guard confirmAccessibilityChange(timeout: .milliseconds(250), processEvents: true, { finished }),
            let image = snapshot, let primary = NSScreen.screens.first,
            Desktop()?.focusedWindowIdentity == target, targetFrame() == bounds
        else { return nil }

        var frame = bounds
        frame.origin.y = primary.frame.maxY - bounds.maxY
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.level = .floating
        let view = NSImageView(frame: CGRect(origin: .zero, size: bounds.size))
        view.image = NSImage(cgImage: image, size: bounds.size)
        // Clip the backdrop caught in the corners of the rectangular screen capture.
        view.wantsLayer = true
        view.layer?.cornerCurve = .continuous
        view.layer?.cornerRadius = zenCornerRadius(windowCornerRadii(target.id))
        view.layer?.masksToBounds = true
        panel.contentView = view
        panel.orderFrontRegardless()
        panel.display()
        // The next Accessibility call can block the main thread through the entire animation.
        CATransaction.flush()
        return panel
    }

    func dismissZenOverlay(_ panel: NSPanel) {
        let start = CACurrentMediaTime()
        while panel.alphaValue > 0 {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.008))
            panel.alphaValue = max(0, 1 - (CACurrentMediaTime() - start) / 0.08)
        }
        panel.orderOut(nil)
    }
}
