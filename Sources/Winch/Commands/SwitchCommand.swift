import AppKit

enum SwitchHold: UInt8 {
    case command = 1
    case option = 2

    var modifier: NSEvent.ModifierFlags { self == .command ? .command : .option }
    var label: String { self == .command ? "Command" : "Option" }
    var symbol: String { self == .command ? "command" : "option" }
}

struct SwitchCommand: Equatable {
    static let defaultThumbnailWidth = 280
    static let thumbnailWidths = 128...640

    var byApplication = false
    var desktopScope: SwitchDesktopScope = .current
    var hold: SwitchHold?
    var showPreviews = true
    var requestPreviewAccess = false
    var thumbnailWidth = Self.defaultThumbnailWidth

    static func usage(invocation: String) -> String {
        """
        Usage: \(invocation) [-app] [-desktop=all|current|screen] [-hold=cmd|option] [-thumbnail-size \(thumbnailWidths.lowerBound)–\(thumbnailWidths.upperBound)] [-no-previews]
               \(invocation) -request-preview-access

        Tab or arrows to select, Return to switch, Escape to cancel.
        With -hold, run the shortcut again to cycle and release the modifier to switch.
        Thumbnail width defaults to \(defaultThumbnailWidth) screen points.
        """
    }

    init?(arguments: [String]) {
        var options = arguments.map { $0.hasPrefix("--") ? String($0.dropFirst()) : $0 }[...]
        if options.elementsEqual(["-request-preview-access"]) {
            requestPreviewAccess = true
            return
        }
        while let argument = options.popFirst() {
            switch argument {
            case "-app": byApplication = true
            case "-desktop=all": desktopScope = .all
            case "-desktop=current", "-display=all": desktopScope = .current
            case "-desktop=screen", "-display=current": desktopScope = .screen
            case "-hold=cmd", "-hold=command":
                guard hold != .option else { return nil }
                hold = .command
            case "-hold=option", "-hold-option":
                guard hold != .command else { return nil }
                hold = .option
            case "-thumbnail-size",
                _ where argument.hasPrefix("-thumbnail-size="):
                let rawSize = argument == "-thumbnail-size" ? options.popFirst() : String(argument.dropFirst("-thumbnail-size=".count))
                guard let value = rawSize.flatMap(Int.init), Self.thumbnailWidths.contains(value) else { return nil }
                thumbnailWidth = value
            case "-no-previews": showPreviews = false
            default: return nil
            }
        }
    }

    @MainActor
    func run(cycles: SwitchCycleSocket?) throws(WinchError) {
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
        let previewsAvailable = showPreviews && CGPreflightScreenCaptureAccess()

        var recent: [WindowIdentity] = []
        var requestPermission = false
        let savedHistory =
            (try? desktop.withWindowHistory(skipIfBusy: true) { history in
                recent = history.recentWindows
                if showPreviews && !previewsAvailable && history.requestedPreviewAccess != true {
                    history.requestedPreviewAccess = true
                    requestPermission = true
                }
            }) != nil
        defer {
            if savedHistory && requestPermission { _ = CGRequestScreenCaptureAccess() }
        }
        let desktops = desktopScope == .all ? SwitchDesktops() : nil
        if desktopScope == .all && desktops == nil {
            throw WinchError("All-desktops switching is unavailable on this macOS version.")
        }
        let visible = desktop.visibleWindows()
        let other = desktops?.windowsOnOtherDesktops(in: desktop.allWindows(), excluding: visible) ?? []
        let candidates = desktop.switchCandidates(
            windows: visible, otherDesktopWindows: other, focused: source, recent: recent, byApplication: byApplication
        ) { frame in
            desktopScope != .screen || displayIndex(for: frame, in: bounds) == activeDisplay
        }
        guard !candidates.isEmpty else { throw WinchError("No switchable windows found.") }
        let startsOnCurrent = candidates.first?.identity == source
        let initialIndex = hold != nil && startsOnCurrent && candidates.count > 1 ? 1 : 0

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let controller = SwitchPanel(
            candidates: candidates, initialIndex: initialIndex, area: screen.visibleFrame,
            hold: hold, showPreviews: previewsAvailable, thumbnailWidth: CGFloat(thumbnailWidth), backingScale: screen.backingScaleFactor,
            cycles: cycles
        )
        guard let selection = try controller.pick() else {
            if app.isActive, let startingApplication {
                app.yieldActivation(to: startingApplication)
                startingApplication.activate(from: .current, options: [])
            }
            return
        }

        let identity = selection.identity
        guard let application = selection.application, !application.isTerminated,
            selection.matchesProcess(
                kernelLaunch: processLaunchDate(for: identity.pid),
                appLaunch: NSRunningApplication(processIdentifier: identity.pid)?.windowIdentityLaunchDate
            )
        else { throw WinchError("The selected window is no longer available.") }

        if selection.otherDesktop {
            guard let desktops, desktops.reveal(identity) else { throw WinchError("Could not switch to the selected desktop.") }
        }
        if application.isHidden { application.unhide() }
        let window =
            selection.otherDesktop
            ? desktop.windowAfterDesktopSwitch(identity)
            : desktop.findWindow(id: identity.id, pid: identity.pid)
        guard let window else { throw WinchError("The selected window is no longer available.") }

        // The Space can become current before its windows appear. Hand off activation
        // only after the selected window is ready on the destination Space.
        app.yieldActivation(to: application)
        guard desktop.focus(window, for: identity.pid, timeout: .milliseconds(350), visibleTarget: identity) else {
            throw WinchError("The selected window could not be focused.")
        }
        try? desktop.withWindowHistory(skipIfBusy: true) { history in
            history.recordSwitcherFocus(from: source, to: identity)
        }
    }
}
