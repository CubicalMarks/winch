import AppKit
import Winch

enum SwitchHold: Int8 {
    case command = 1
    case option = 2

    var modifier: NSEvent.ModifierFlags { self == .command ? .command : .option }
    var label: String { self == .command ? "Command" : "Option" }
    var symbol: String { self == .command ? "command" : "option" }
}

enum SwitchStyle: String {
    case thumbnails, icons, list
}

struct SwitchCommand: Equatable {
    static let defaultThumbnailWidth = 280
    static let thumbnailWidths = 128...640
    static let defaultFadeMilliseconds = 250
    static let fadeMillisecondsRange = 0...500

    var byApplication = false
    var desktopScope: SwitchDesktopScope = .current
    var hold: SwitchHold?
    var reverse = false
    var showPreviews = true
    var style: SwitchStyle = .thumbnails
    var requestPreviewAccess = false
    var thumbnailWidth = Self.defaultThumbnailWidth
    var fadeMilliseconds = 0

    static let usage = """
        Usage: winch-switch [OPTIONS] | -help | -version

        Selection
          -app                     Show one window per application.
          -desktop=current         Active Spaces on all displays (default).
          -desktop=screen          Active Space on the picker’s display.
          -desktop=all             Include inactive Spaces and show their numbers.
          -hold=cmd|option         Cycle on repeat and switch on release.
          -reverse                 Start at the last card or cycle backward.

        Windows in scope appear in focus order, most recent first.
        Hidden and minimized windows come last.

        Appearance
          -style=STYLE             thumbnails (default), icons or list
          -thumbnail-size POINTS   Width from \(thumbnailWidths.lowerBound) to \(thumbnailWidths.upperBound) points (default \(defaultThumbnailWidth)).
          -no-previews             Use app icons instead of previews.
          -request-preview-access  Request Screen Recording access and exit.
          -fade [MS]               Fade in and out over \(defaultFadeMilliseconds) ms each way, or set
                                   \(fadeMillisecondsRange.lowerBound) to \(fadeMillisecondsRange.upperBound) ms. Reduce Motion disables fades.

        Keys
          Tab or arrows to select, Return to switch, Escape to cancel.
          With -hold, M minimizes or restores the window, H hides or unhides
          its app, W closes the window and Q quits the app.
          M and H keep the same card selected. Press again to reverse.
          Releasing the modifier leaves it hidden or minimized.
          W can close windows on other Spaces without switching to them.
          With -hold, A edits aliases for the selected window. Release the
          modifier, then Return saves or Escape cancels back to the picker.
          Return on an empty field goes back without assigning a name.
          Select another window and press the same modifier with A to edit again.
          Type to search by app, title or alias. With -hold, press S first, then
          release the modifier and type. Selecting a minimized window restores it.
        """

    init?(arguments: [String]) {
        var options = arguments[...]
        if options.elementsEqual(["-request-preview-access"]) {
            requestPreviewAccess = true
            return
        }
        while let argument = options.popFirst() {
            switch argument {
            case "-app": byApplication = true
            case "-reverse": reverse = true
            case "-desktop=all": desktopScope = .all
            case "-desktop=current", "-display=all": desktopScope = .current
            case "-desktop=screen", "-display=current": desktopScope = .screen
            case _ where argument.hasPrefix("-style="):
                guard let style = SwitchStyle(rawValue: String(argument.dropFirst("-style=".count))) else { return nil }
                self.style = style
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
            case "-fade" where options.isEmpty || options.first?.hasPrefix("-") == true:
                fadeMilliseconds = Self.defaultFadeMilliseconds
            case "-fade",
                _ where argument.hasPrefix("-fade="):
                let duration = argument == "-fade" ? options.popFirst() : String(argument.dropFirst("-fade=".count))
                guard let value = duration.flatMap(Int.init), Self.fadeMillisecondsRange.contains(value) else { return nil }
                fadeMilliseconds = value
            case "-no-previews": showPreviews = false
            default: return nil
            }
        }
    }

    var wantsPreviews: Bool { showPreviews && style == .thumbnails }

    func shouldRequestPreviewAccess(available: Bool, launcher: pid_t, history: inout WindowHistory) -> Bool {
        guard wantsPreviews else { return false }
        if available {
            if history.previewAccessRequestPID == launcher { history.previewAccessRequestPID = nil }
            return false
        }
        guard history.previewAccessRequestPID != launcher else { return false }
        history.previewAccessRequestPID = launcher
        return true
    }

    static let discoveryTimeout: Duration = .milliseconds(180)

    static func requestPreviewPermission(
        budget: inout AccessibilityReadBudget, request: () -> Bool = CGRequestScreenCaptureAccess
    ) -> Bool {
        let granted = request()
        // Time spent answering the system prompt must not exhaust window discovery.
        budget = AccessibilityReadBudget(duration: discoveryTimeout)
        return granted
    }

    @MainActor
    func run(cycles: SwitchCycleSocket?) throws(WinchError) {
        let timing = ProcessInfo.processInfo.environment["WINCH_SWITCH_DISCOVERY_TIMING"] == "1" ? SwitchDiscoveryTiming() : nil
        let windowRead = WindowRead { SwitchWindowList(scope: desktopScope) }
        let startingApplication = NSWorkspace.shared.frontmostApplication
        var discoveryBudget = AccessibilityReadBudget(duration: Self.discoveryTimeout)
        guard let desktop = Desktop(budget: discoveryBudget) else { throw WinchError("Could not read the active desktop.") }
        timing?.mark("focused_window")
        let focusedFrame = desktop.focusedWindow?.frame
        var display: (bounds: [CGRect], index: Int, screen: NSScreen)?
        let selectDisplay: @MainActor () -> Void = {
            let displays = desktop.screenDisplays()
            let bounds = displays.map(\.bounds)
            let index = switchDisplayIndex(focusedFrame: focusedFrame, pointer: desktop.pointerLocation, displays: bounds)
            if let active = index ?? displays.firstIndex(where: { $0.screen == NSScreen.main }) ?? displays.indices.first {
                display = (bounds, active, displays[active].screen)
            }
        }
        // Screen-scoped discovery needs the display before it can filter windows.
        if desktopScope == .screen {
            selectDisplay()
            guard display != nil else { throw WinchError("Could not find a display for the window switcher.") }
        }
        let source = desktop.focusedWindowIdentity
        var previewsAvailable = wantsPreviews && CGPreflightScreenCaptureAccess()
        timing?.mark("scope_and_permissions")

        var recent: [WindowIdentity] = []
        var requestPermission = false
        try? Desktop.withWindowHistory(skipIfBusy: true) { history in
            recent = history.recentWindows
            requestPermission = shouldRequestPreviewAccess(available: previewsAvailable, launcher: getppid(), history: &history)
        }
        timing?.mark("history")
        // Request outside the history lock and before presenting or committing a selection.
        if requestPermission {
            previewsAvailable = Self.requestPreviewPermission(budget: &discoveryBudget)
            // A release during the permission dialog must not switch windows.
            if let hold, !NSEvent.modifierFlags.contains(hold.modifier) { return }
        }
        let panelStyle: SwitchStyle = wantsPreviews && !previewsAvailable ? .icons : style
        let desktops = Spaces()
        if desktopScope == .all && desktops == nil {
            throw WinchError("All-desktops switching is unavailable on this macOS version.")
        }
        // The permission dialog can outlive the snapshot taken at launch.
        let windows = requestPermission ? SwitchWindowList(scope: desktopScope) : windowRead.wait()
        timing?.mark("window_server")
        let whileReadingApps = desktopScope == .screen ? nil : selectDisplay
        let (candidates, retry) = desktop.switchCandidates(
            windows: windows, desktops: desktops, scope: desktopScope, focused: source, recent: recent,
            budget: discoveryBudget, timing: timing, whileReadingApps: whileReadingApps
        ) { frame in
            guard self.desktopScope == .screen, let display else { return true }
            return displayIndex(for: frame, in: display.bounds) == display.index
        }
        timing?.report(windows: candidates.count)
        guard let screen = display?.screen else { throw WinchError("Could not find a display for the window switcher.") }
        guard !candidates.isEmpty else { throw WinchError("No switchable windows found.") }
        let startsOnCurrent = candidates.first?.identity == source
        let initialOffset = reverse ? -1 : (hold != nil && startsOnCurrent ? 1 : 0)

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let controller = SwitchPanel(
            candidates: candidates, initialOffset: initialOffset, area: screen.visibleFrame,
            hold: hold, showPreviews: previewsAvailable, thumbnailWidth: CGFloat(thumbnailWidth), backingScale: screen.backingScaleFactor,
            fadeDuration: TimeInterval(fadeMilliseconds) / 1000, cycles: cycles, style: panelStyle, byApplication: byApplication
        )
        let recovery = retry.map { read in
            Task { controller.appendRecovered(await read()) }
        }
        defer { recovery?.cancel() }
        let selection = try controller.pick { (selection) throws(WinchError) in
            try focus(selection, from: source, in: desktop, using: desktops)
        }
        if selection == nil, controller.shouldRestoreFocus, app.isActive, let startingApplication, !startingApplication.isHidden {
            app.yieldActivation(to: startingApplication)
            startingApplication.activate(from: .current, options: [])
        }
    }

    @MainActor
    private func focus(
        _ selection: SwitchCandidate, from source: WindowIdentity?, in desktop: Desktop, using desktops: Spaces?
    ) throws(WinchError) {
        let identity = selection.identity
        guard let application = selection.liveApplication else { throw WinchError("The selected window is no longer available.") }

        let window = try desktop.windowForFocus(identity, app: application, onOtherSpace: selection.otherDesktop, spaces: desktops)

        // The Space can become current before its windows appear. Hand off activation
        // only after the selected window is ready on the destination Space.
        NSApp.yieldActivation(to: application)
        guard desktop.focus(window, for: identity.pid, timeout: .milliseconds(350), visibleTarget: identity) else {
            throw WinchError("The selected window could not be focused.")
        }
        try? Desktop.withWindowHistory(waitForLock: .milliseconds(50)) { history in
            history.recordFocus(from: source, to: identity)
        }
    }
}
