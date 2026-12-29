import SwiftUI

// Finder sends a reopen event when the updater already owns the app process.
final class UpdateDelegate: NSObject, NSApplicationDelegate {
    let openSetup: () -> Void

    init(openSetup: @escaping () -> Void) { self.openSetup = openSetup }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSetup()
        return false
    }
}

struct UpdateDialog: View {
    @State private var title = "Checking for updates…"
    @State private var detail = ""
    @State private var busy = true
    @State private var installed = ""
    @State private var latest = ""
    @State private var available = false

    @MainActor private static weak var current: NSWindow?

    private static func bringForward(highlight: Bool) {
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

    static func run() {
        // Claim the dialog before starting a check, even for simultaneous launches.
        let name = "io.github.cubicalmarks.winch.update.\(getuid()).\(Bundle.main.bundlePath)" as CFString
        guard
            let port = CFMessagePortCreateLocal(
                nil, name,
                { _, _, _, _ in
                    MainActor.assumeIsolated { UpdateDialog.bringForward(highlight: true) }
                    return nil
                }, nil, nil)
        else {
            guard let existing = CFMessagePortCreateRemote(nil, name),
                CFMessagePortSendRequest(existing, 0, nil, 1, 0, nil, nil) == kCFMessagePortSuccess
            else {
                WinchLauncher.alert("Couldn’t open the updater", "Try checking for updates again.")
                return
            }
            return
        }
        defer { CFMessagePortInvalidate(port) }
        let app = NSApplication.shared
        let host = NSHostingController(rootView: Self())
        host.sizingOptions = []
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.setContentSize(NSSize(width: 376, height: 246))
        window.collectionBehavior.insert(.moveToActiveSpace)
        current = window
        CFMessagePortSetDispatchQueue(port, .main)
        window.center()
        bringForward(highlight: false)
        withExtendedLifetime(window) { app.run() }
    }

    var body: some View {
        VStack(spacing: 12) {
            Spacer(minLength: 0)
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().frame(width: 64, height: 64)
            Text(title).font(.system(size: 15, weight: .semibold)).multilineTextAlignment(.center)
            if !detail.isEmpty {
                Text(detail).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .lineLimit(4).help(detail)
            }
            Spacer(minLength: 0)
            if busy {
                ProgressView().progressViewStyle(.linear)
            } else {
                HStack {
                    if !latest.isEmpty, let url = URL(string: "https://github.com/CubicalMarks/winch/releases/tag/v" + latest) {
                        Link("Release Notes", destination: url)
                    }
                    Spacer()
                    if available {
                        Button("Later") { NSApp.terminate(nil) }.keyboardShortcut(.cancelAction)
                        Button("Update Winch") {
                            busy = true
                            available = false
                            title = "Downloading and installing Winch \(latest)…"
                            detail = ""
                            Task { await update(install: true) }
                        }.keyboardShortcut(.defaultAction)
                    } else {
                        Button("Done") { NSApp.terminate(nil) }.keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
        .padding([.top, .horizontal], 20).padding(.bottom, 16).ignoresSafeArea()
        .task { await update(install: false) }
    }

    private func update(install: Bool) async {
        defer { busy = false }
        do {
            let output = try await Self.runScript(install ? ["install", installed, latest] : ["check"])
            if install {
                title = "Winch updated"
                detail = "Winch \(latest) is installed."
                return
            }
            let fields = output.components(separatedBy: "\t")
            guard fields.count == 3 else { throw UpdateError("Unexpected response from the updater.") }
            installed = fields[0]
            latest = fields[1]
            available = fields[2].isEmpty
            title = available ? "Winch \(latest) is available" : fields[2]
            detail = "Installed  \(installed)\nLatest  \(latest)"
        } catch {
            title = install ? "Couldn’t update Winch" : "Couldn’t check for updates"
            detail = error.localizedDescription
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
