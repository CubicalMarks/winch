import AppKit

package enum WindowAction: String, CaseIterable {
    case close, minimize, restore, raise, fullscreen
    case hide, unhide, quit

    package var affectsApplication: Bool {
        self == .hide || self == .unhide || self == .quit
    }
}

extension NSRunningApplication {
    package func setHidden(_ hidden: Bool) -> Bool {
        isHidden == hidden || requestHidden(hidden) == .changed
    }
}

extension Desktop {
    package func perform(_ action: WindowAction) throws(WinchError) {
        guard let identity = targetIdentity else { throw WinchError("No focused window.") }
        guard targetIsCurrent(identity) else { throw .windowGone }
        let app = targetApplication
        let window = targetWindow
        let success: Bool
        switch action {
        case .hide, .unhide: success = app.setHidden(action == .hide)
        case .quit: success = app.terminate()
        case .close:
            // targeting() accepts an unlisted window only on another Space.
            let target = window ?? AccessibleWindow.unlistedWindow(identity, budget: .init(duration: .milliseconds(100)))
            success = target?.requestClose() == true
        case .minimize, .restore: success = window?.setMinimized(action == .minimize) == true
        case .raise: success = window?.raise() == true
        case .fullscreen: success = window?.toggleFullscreen() == true
        }
        guard success else { throw WinchError("Could not perform \(action.rawValue).") }
    }
}
