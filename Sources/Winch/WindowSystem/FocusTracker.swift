import AppKit
import ApplicationServices

@MainActor
package final class FocusTracker: NSObject {
    private var observer: AXObserver?
    private var retry: Task<Void, Never>?
    private let workspace = NSWorkspace.shared

    package override init() {
        super.init()
        workspace.notificationCenter.addObserver(
            self, selector: #selector(activated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        activated(nil)
    }

    package func stop() {
        workspace.notificationCenter.removeObserver(self)
        detach()
    }

    private func detach() {
        retry?.cancel()
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            self.observer = nil
        }
    }

    @objc private func activated(_ notification: Notification?) {
        detach()
        update()
    }

    private func update(retryActivation: Bool = true, lockRetries: Int = 6) {
        retry?.cancel()
        guard let app = workspace.frontmostApplication, app.activationPolicy == .regular else { return }
        if observer == nil { attach(to: app.processIdentifier) }

        if let window = Desktop(budget: .init(duration: .milliseconds(25)))?.focusedWindowIdentity {
            do {
                try Desktop.withWindowHistory { history in history.observeFocus(window) }
                if observer != nil { return }
            } catch .windowLockBusy {
                // A smooth move can hold the history lock for 500 ms.
                guard lockRetries > 0 else { return }
                return scheduleRetry(for: app, retryActivation: retryActivation, lockRetries: lockRetries - 1)
            } catch { return }
        }
        // A newly activated app may not have a focused window or accept notifications yet.
        if retryActivation { scheduleRetry(for: app, retryActivation: false, lockRetries: lockRetries) }
    }

    private func scheduleRetry(for app: NSRunningApplication, retryActivation: Bool, lockRetries: Int) {
        retry = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled, let self, workspace.frontmostApplication == app else { return }
            update(retryActivation: retryActivation, lockRetries: lockRetries)
        }
    }

    private func attach(to pid: pid_t) {
        // App activation alone misses switches between windows of the same app.
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.025)
        var candidate: AXObserver?
        let callback: AXObserverCallback = { _, _, _, context in
            guard let context else { return }
            let tracker = Unmanaged<FocusTracker>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { tracker.update() }
        }
        guard AXObserverCreate(pid, callback, &candidate) == .success, let candidate,
            AXObserverAddNotification(
                candidate, element, kAXFocusedWindowChangedNotification as CFString,
                Unmanaged.passUnretained(self).toOpaque()) == .success
        else { return }
        observer = candidate
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(candidate), .commonModes)
    }
}
