import AppKit

struct SwitchCommand: Equatable {
    var byApplication = false
    var currentDisplay = false
    var holdOption = false
    var showPreviews = true
    var requestPreviewAccess = false

    static func usage(invocation: String) -> String {
        """
        Usage: \(invocation) [--app] [--display=current] [--hold-option] [--no-previews]
               \(invocation) --request-preview-access

        Tab or arrows to select, Return to switch, Escape to cancel.
        With --hold-option, release Option to switch.
        """
    }

    init?(arguments: [String]) {
        if arguments == ["--request-preview-access"] {
            requestPreviewAccess = true
            return
        }
        for argument in arguments {
            switch argument {
            case "--app": byApplication = true
            case "--display=current": currentDisplay = true
            case "--hold-option": holdOption = true
            case "--no-previews": showPreviews = false
            default: return nil
            }
        }
    }

    @MainActor
    func run() throws(WinchError) {
        let startingApplication = NSWorkspace.shared.frontmostApplication
        guard let desktop = Desktop() else { throw WinchError("Could not read the active desktop.") }
        let displays = desktop.screenDisplays()
        let bounds = displays.map(\.bounds)
        let index = switchDisplayIndex(focusedFrame: desktop.focusedWindow?.frame, pointer: desktop.pointerLocation, displays: bounds)
        guard let activeDisplay = index ?? displays.firstIndex(where: { $0.screen == NSScreen.main }) ?? displays.indices.first else {
            throw WinchError("Could not find a display for the window switcher.")
        }
        let screen = displays[activeDisplay].screen
        let source = desktop.focusedWindowIdentity

        var recent: [WindowIdentity] = []
        try? desktop.withWindowHistory(skipIfBusy: true) { history in
            recent = history.recentWindows
        }
        var windows = desktop.visibleWindows()
        if currentDisplay {
            windows = windows.filter { displayIndex(for: $0.frame, in: bounds) == activeDisplay }
        }
        let candidates = desktop.switchCandidates(windows: windows, focused: source, recent: recent, byApplication: byApplication)
        guard !candidates.isEmpty else { throw WinchError("No switchable windows found.") }
        let startsOnCurrent = candidates.first?.identity == source
        let initialIndex = holdOption && startsOnCurrent && candidates.count > 1 ? 1 : 0

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let controller = SwitchPanel(
            candidates: candidates, initialIndex: initialIndex, area: screen.visibleFrame,
            holdOption: holdOption, showPreviews: showPreviews
        )
        guard let selection = try controller.pick() else {
            if app.isActive, let startingApplication {
                app.yieldActivation(to: startingApplication)
                startingApplication.activate(from: .current, options: [])
            }
            return
        }

        guard let candidate = desktop.visibleWindow(matching: selection.identity),
            let window = desktop.findWindow(candidate),
            let application = NSRunningApplication(processIdentifier: candidate.pid)
        else { throw WinchError("The selected window is no longer available.") }

        app.yieldActivation(to: application)
        guard desktop.focus(window, for: candidate, timeout: .milliseconds(350)) else {
            throw WinchError("The selected window could not be focused.")
        }
        try? desktop.withWindowHistory(skipIfBusy: true) { history in
            if source != selection.identity {
                history.recordFocus(from: source, to: selection.identity)
                history.focusStackTraversal = nil
            }
        }
    }
}
