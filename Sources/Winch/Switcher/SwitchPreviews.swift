import CoreGraphics
import ScreenCaptureKit

@discardableResult
func requestSwitcherPreviewAccess() -> Int32 {
    if CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() { return 0 }
    return fail("Allow Screen Recording in System Settings to enable window previews.")
}

@MainActor
func loadSwitcherPreviews(
    for identities: [WindowIdentity], receive: (WindowIdentity, CGImage) -> Void
) async {
    guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return }
    let windows = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
    for identity in identities {
        guard !Task.isCancelled else { return }
        guard let window = windows[identity.id], window.owningApplication?.processID == identity.pid,
            window.frame.width > 0, window.frame.height > 0
        else { continue }
        let scale = min(420 / window.frame.width, 240 / window.frame.height, 1)
        let configuration = SCStreamConfiguration()
        configuration.width = max(1, Int(window.frame.width * scale))
        configuration.height = max(1, Int(window.frame.height * scale))
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        let filter = SCContentFilter(desktopIndependentWindow: window)
        if let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration),
            !Task.isCancelled
        {
            receive(identity, image)
        }
    }
}
