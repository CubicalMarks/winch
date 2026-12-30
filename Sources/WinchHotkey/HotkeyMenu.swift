import AppKit
import WinchVersion

@MainActor
final class HotkeyMenu: NSObject {
    private let preferences = WinchPreferences(environment: ProcessInfo.processInfo.environment)
    private let marker: String
    private var item: NSStatusItem?
    private weak var listener: HotkeyListener?
    private lazy var reloadItem = menuItem("Reload Shortcuts", "arrow.clockwise", #selector(reload))
    private lazy var tracking = menuItem("Track Window Focus", nil, #selector(toggleTracking))
    private lazy var pause = menuItem("Pause Shortcuts", "pause.fill", #selector(togglePause))

    private let configPath: String?
    private var pendingReload: Task<Void, Never>?
    private var feedback: Task<Void, Never>?

    init(marker: String, configPath: String?) {
        self.configPath = configPath
        self.marker = marker
        super.init()
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(refresh), name: WinchPreferences.changed, object: HotkeyAgent.home,
            suspensionBehavior: .deliverImmediately)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(reloadBindings), name: HotkeyAgent.reloadRequested, object: HotkeyAgent.home,
            suspensionBehavior: .deliverImmediately)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(changePause), name: HotkeyAgent.pauseRequested, object: HotkeyAgent.home,
            suspensionBehavior: .deliverImmediately)
        refresh()
    }

    @objc private func changePause(_ note: Notification) {
        guard let paused = note.userInfo?["paused"] as? Bool else { return }
        setPaused(paused)
        HotkeyAgent.respond(to: note.userInfo?["request"] as? String, applied: listener?.paused == paused)
    }

    @objc private func reloadBindings(_ notification: Notification) {
        loadBindings(
            showError: false, request: notification.userInfo?["request"] as? String, revision: notification.userInfo?["revision"] as? Data)
    }

    private func loadBindings(showError: Bool, request: String? = nil, revision: Data? = nil) {
        refresh()
        // Never take commands from a notification. Validate our own file off the event tap thread.
        let path = configPath
        pendingReload?.cancel()
        feedback?.cancel()
        let earliestResult = ContinuousClock.now + .milliseconds(240)
        fadeIcon()
        item?.button?.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: "Reloading shortcuts")
        pendingReload = Task { [listener] in
            var applied = false
            defer {
                HotkeyAgent.respond(to: request, applied: applied)
                if !Task.isCancelled { showResult(applied, after: earliestResult) }
            }
            guard let listener else { return }
            do {
                let config = try await Task.detached { try HotkeyConfiguration.load(explicitPath: path, expectedRevision: revision) }.value
                guard !Task.isCancelled else { return }
                guard !config.bindings.isEmpty else { throw HotkeyError("Cannot reload empty bindings.") }
                guard self.listener === listener else { return }
                listener.reload(config.bindings)
                applied = true
            } catch {
                guard !Task.isCancelled else { return }
                if showError { NSAlert(error: error).runModal() } else { reportHotkeyError(error.localizedDescription) }
            }
        }
    }

    private func fadeIcon() {
        guard let button = item?.button, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.14
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        button.layer?.add(fade, forKey: "icon")
    }

    private func showResult(_ applied: Bool, after deadline: ContinuousClock.Instant) {
        guard let button = item?.button else { return }
        feedback = Task {
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard !Task.isCancelled else { return }
            fadeIcon()
            button.image = NSImage(
                systemSymbolName: applied ? "checkmark" : "exclamationmark.triangle",
                accessibilityDescription: applied ? "Shortcuts reloaded" : "Reload failed")
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            fadeIcon()
            button.image = .winchHook()
        }
    }

    func interrupt() {
        guard let app = NSApp else { return CFRunLoopStop(CFRunLoopGetCurrent()) }
        app.stop(nil)
        if let event = NSEvent.otherEvent(
            with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, subtype: 0, data1: 0, data2: 0
        ) {
            app.postEvent(event, atStart: true)
        }
    }

    private func menuItem(_ title: String, _ symbol: String?, _ action: Selector) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        if let symbol { entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        return entry
    }

    private func headerItem() -> NSMenuItem {
        let header = menuItem(WinchVersion.banner("Winch"), nil, #selector(about))
        let title = NSMutableAttributedString(
            string: header.title, attributes: [.font: NSFont.menuFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor])
        title.addAttribute(
            .font, value: NSFont.systemFont(ofSize: 12, weight: .semibold), range: (header.title as NSString).range(of: "Winch"))
        header.attributedTitle = title
        header.toolTip = "About Winch"
        return header
    }

    @objc private func refresh(_ notification: Notification? = nil) {
        do {
            let enabled = try preferences.enabled(.trackFocus)
            tracking.state = enabled ? .on : .off
            listener?.setTracking(enabled)
        } catch { reportHotkeyError(error.localizedDescription) }
        do {
            if try preferences.enabled(.menubar) {
                guard item == nil else { return }
                if NSApp == nil {
                    let app = NSApplication.shared
                    app.setActivationPolicy(.accessory)
                    app.finishLaunching()
                    // Leave the headless loop without detaching the keyboard tap.
                    if listener != nil { CFRunLoopStop(CFRunLoopGetCurrent()) }
                }
                let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                status.button?.wantsLayer = true
                status.button?.image = .winchHook()
                let menu = NSMenu()
                menu.autoenablesItems = false
                menu.addItem(headerItem())
                menu.addItem(.separator())
                menu.addItem(menuItem("Edit Shortcuts…", "keyboard", #selector(edit)))
                menu.addItem(reloadItem)
                menu.addItem(.separator())
                menu.addItem(pause)
                menu.addItem(tracking)
                if Self.resources != nil {
                    menu.addItem(.separator())
                    menu.addItem(menuItem("Check for Updates…", "arrow.down.circle", #selector(update)))
                    menu.addItem(menuItem("Manage Winch…", "gearshape", #selector(manage)))
                }
                menu.addItem(.separator())
                menu.addItem(menuItem("Hide Menu Bar Icon", "eye.slash", #selector(hide)))
                menu.addItem(menuItem("Quit Winch", "power", #selector(quit)))
                status.menu = menu
                item = status
                updateStatus()
            } else if let item {
                feedback?.cancel()
                setPaused(false)
                item.menu?.removeAllItems()
                NSStatusBar.system.removeStatusItem(item)
                self.item = nil
            }
        } catch { reportHotkeyError(error.localizedDescription) }
    }

    private func updateStatus() {
        guard let item else { return }
        reloadItem.isEnabled = listener != nil
        let paused = listener?.paused == true
        pause.isEnabled = listener != nil
        pause.title = listener == nil ? "Shortcuts Unavailable" : paused ? "Resume Shortcuts" : "Pause Shortcuts"
        pause.image = NSImage(systemSymbolName: paused ? "play.fill" : "pause.fill", accessibilityDescription: nil)
        if #available(macOS 27, *) {
            // NSMenuItem.ImageVisibility.visible (1) or .automatic (0) when building with the macOS 26 SDK.
            pause.setValue(paused ? 1 : 0, forKey: "preferredImageVisibility")
        }
        item.button?.appearsDisabled = paused || listener == nil
        item.button?.toolTip = paused ? "Winch — Shortcuts paused" : "Winch"
    }

    func run(_ listener: HotkeyListener) {
        self.listener = listener
        refresh()
        reportStatus()
        defer {
            self.listener = nil
            updateStatus()
        }
        if NSApp == nil { CFRunLoopRun() }
        NSApp?.run()
    }

    // Keep management available while the agent waits for config or permissions.
    func wait() {
        let until = Date(timeIntervalSinceNow: 1)
        if NSApp == nil { RunLoop.current.run(until: until) }
        while let event = NSApp?.nextEvent(matching: .any, until: until, inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
    }

    @objc private func togglePause() {
        guard let listener else { return }
        setPaused(!listener.paused)
    }

    private func setPaused(_ paused: Bool) {
        guard let listener, listener.paused != paused else { return }
        fadeIcon()
        listener.paused = paused
        reportStatus()
    }

    private func reportStatus() {
        let state: HotkeyAgent.Status = listener?.paused == true ? .paused : .active
        try? "\(getpid()) \(state.rawValue)".write(toFile: marker, atomically: true, encoding: .utf8)
        updateStatus()
    }

    private static var resources: URL? {
        guard let binary = Bundle.main.executableURL, binary.deletingLastPathComponent().lastPathComponent == "MacOS" else { return nil }
        return binary.deletingLastPathComponent().deletingLastPathComponent().appending(path: "Resources")
    }

    private static func performAction(_ action: () throws -> Void) {
        do { try action() } catch { NSAlert(error: error).runModal() }
    }

    private static func start(_ executable: URL, _ arguments: [String]) {
        performAction {
            let task = Process()
            task.executableURL = executable
            task.arguments = arguments
            task.environment = HotkeyListener.commandEnvironment(ProcessInfo.processInfo.environment)
            try task.run()
        }
    }

    @objc private func edit() {
        if let executable = Bundle.main.executableURL { Self.start(executable, ["-edit"]) }
    }

    @objc private func reload() { loadBindings(showError: true) }

    @objc private func about() { Self.showAbout() }

    @objc private func manage() {
        guard let resources = Self.resources else { return }
        Self.start(URL(fileURLWithPath: "/usr/bin/open"), ["-b", "com.apple.Terminal", resources.appending(path: "Setup.command").path])
    }

    @objc private func update() { Self.showAbout(check: true) }

    static func showAbout(check: Bool = false) {
        guard let resources else {
            // Standalone builds have no app bundle or updater.
            NSApp.activate()
            NSApp.orderFrontStandardAboutPanel(options: [
                .applicationName: "Winch", .applicationVersion: WinchVersion.current, .version: "",
                .applicationIcon: NSImage(data: Data(PackageResources.mark_png))!,
            ])
            return
        }
        // LaunchServices keeps the updater alive when the installer restarts this agent.
        let app = resources.deletingLastPathComponent().deletingLastPathComponent()
        start(URL(fileURLWithPath: "/usr/bin/open"), ["-n", app.path, "--args", check ? "-check-updates" : "-about"])
    }

    @objc private func toggleTracking() {
        Self.performAction { try preferences.set(.trackFocus, to: tracking.state != .on) }
    }

    @objc private func hide() { Self.performAction { try preferences.set(.menubar, to: false) } }

    @objc private func quit() {
        // KeepAlive would immediately relaunch us on a normal exit.
        Self.start(URL(fileURLWithPath: "/bin/launchctl"), ["bootout", "gui/\(getuid())/\(HotkeyAgent.label)"])
    }
}
