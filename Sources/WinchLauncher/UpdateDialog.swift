import SwiftUI
import WinchVersion

// Finder sends a reopen event when the updater already owns the app process.
@MainActor @Observable
final class UpdateDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Task { await openSetup() }
        return false
    }

    enum Phase { case about, checking, available, installing, finished, failed }
    private(set) var phase = Phase.about
    private(set) var installed = WinchVersion.current
    private(set) var latest = ""
    private(set) var message = ""
    private weak var current: NSWindow?
    private let updateHeight: CGFloat = 300

    private func bringForward(highlight: Bool) {
        guard let window = current else { return }
        if NSApp.isHidden { NSApp.unhide(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        window.orderFrontRegardless()

        guard highlight else { return }
        let flash = CABasicAnimation(keyPath: "backgroundColor")
        flash.fromValue = NSColor.controlAccentColor.withAlphaComponent(0.24).cgColor
        flash.toValue = NSColor.clear.cgColor
        flash.duration = 0.45
        window.contentView?.layer?.add(flash, forKey: "highlight")
    }

    func run(check: Bool) {
        // Claim the dialog before starting a check, even for simultaneous launches.
        let name = "io.github.cubicalmarks.winch.update.\(getuid()).\(Bundle.main.bundlePath)" as CFString
        guard
            let port = CFMessagePortCreateLocal(
                nil, name,
                { _, message, _, _ in
                    MainActor.assumeIsolated {
                        guard let delegate = NSApp.delegate as? UpdateDelegate else { return }
                        delegate.bringForward(highlight: true)
                        if message == 1 { delegate.checkForUpdates() }
                    }
                    return nil
                }, nil, nil)
        else {
            guard let existing = CFMessagePortCreateRemote(nil, name),
                CFMessagePortSendRequest(existing, check ? 1 : 0, nil, 1, 0, nil, nil) == kCFMessagePortSuccess
            else {
                WinchLauncher.alert("Couldn’t open About Winch", "Try again.")
                return
            }
            return
        }
        defer { CFMessagePortInvalidate(port) }
        let app = NSApplication.shared
        let host = NSHostingController(rootView: UpdateDialog(model: self))
        host.sizingOptions = []
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .fullSizeContentView]
        window.title = "About Winch"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.setContentSize(NSSize(width: 376, height: check ? updateHeight : 248))
        window.collectionBehavior.insert(.moveToActiveSpace)
        current = window
        CFMessagePortSetDispatchQueue(port, .main)
        window.center()
        bringForward(highlight: false)
        if check { checkForUpdates() }
        withExtendedLifetime(window) { app.run() }
    }

    func checkForUpdates() {
        guard phase == .about || phase == .failed else { return }
        if let window = current, window.frame.height < updateHeight {
            var frame = window.frame
            frame.origin.y = frame.maxY - updateHeight
            frame.size.height = updateHeight
            if let screen = window.screen {
                frame.origin.y = max(frame.minY, screen.visibleFrame.minY)
            }
            window.setFrame(frame, display: true)
        }
        latest = ""
        phase = .checking
        message = "Checking for updates…"
        Task { await update(install: false) }
    }

    func install() {
        guard phase == .available else { return }
        phase = .installing
        message = "Downloading and installing Winch \(latest)…"
        Task { await update(install: true) }
    }

    private func update(install: Bool) async {
        do {
            let output = try await Self.runScript(install ? ["install", installed, latest] : ["check"])
            if install {
                installed = latest
                message = "Winch updated."
                phase = .finished
                return
            }
            let fields = output.components(separatedBy: "\t")
            guard fields.count == 3 else { throw UpdateError("Unexpected response from the updater.") }
            installed = fields[0]
            latest = fields[1]
            phase = fields[2].isEmpty ? .available : .finished
            message = phase == .available ? "Winch \(latest) is available." : fields[2]
        } catch {
            latest = ""
            phase = .failed
            message = error.localizedDescription
        }
    }

    private struct UpdateError: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    @concurrent private static func runScript(_ arguments: [String]) async throws -> String {
        guard let script = Bundle.main.path(forResource: "update", ofType: "sh") else {
            throw UpdateError("The update script is missing.")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script] + arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
        guard process.terminationStatus == 0 else {
            throw UpdateError(output.split(separator: "\n").last.map(String.init) ?? "Please try again.")
        }
        return output
    }
}

private struct UpdateDialog: View {
    let model: UpdateDelegate

    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
            VStack(spacing: 3) {
                Text("Winch").font(.title2.bold())
                Text("Command-line window manager for macOS").font(.callout)
                Text("Version \(model.installed)").foregroundStyle(.secondary)
            }
            HStack(spacing: 16) {
                Link("Website", destination: URL(string: "https://winch.terminal.se/")!)
                Link("Documentation", destination: URL(string: "https://winch.terminal.se/docs.html")!)
                Link("GitHub", destination: URL(string: "https://github.com/CubicalMarks/winch")!)
            }.padding(.top, 6)
            if model.message.isEmpty {
                Spacer(minLength: 0)
            } else {
                Text(model.message).multilineTextAlignment(.center).lineLimit(3).help(model.message)
                    .frame(maxHeight: .infinity)
            }
            if model.phase == .checking || model.phase == .installing {
                ProgressView().progressViewStyle(.linear)
            } else {
                HStack {
                    if !model.latest.isEmpty, let url = URL(string: "https://github.com/CubicalMarks/winch/releases/tag/v" + model.latest) {
                        Link("Release Notes", destination: url)
                        Spacer()
                    }
                    if model.phase == .available {
                        Button("Later") { NSApp.terminate(nil) }.keyboardShortcut(.cancelAction)
                        Button("Update Winch") { model.install() }.keyboardShortcut(.defaultAction)
                    } else {
                        if model.phase == .about || model.phase == .failed {
                            Button("Check for Updates…") { model.checkForUpdates() }
                        }
                        Button("Done") { NSApp.terminate(nil) }.keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
        .padding(20).ignoresSafeArea()
    }
}
