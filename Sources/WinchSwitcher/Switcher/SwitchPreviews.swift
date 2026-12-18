import CoreGraphics
import Foundation
import ScreenCaptureKit
import Winch

@discardableResult
func requestSwitcherPreviewAccess() -> Int32 {
    if CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() { return 0 }
    return fail("Allow Screen Recording in System Settings to enable window previews.")
}

struct SwitchPreviewBatch<Image> {
    private var ready: [WindowIdentity: Image] = [:]
    private var revealed = false
    private(set) var displayed: [WindowIdentity: Image]
    private(set) var selected: WindowIdentity

    init(selected: WindowIdentity, cached: [WindowIdentity: Image] = [:]) {
        self.selected = selected
        displayed = cached
    }

    mutating func receive(_ image: Image, for identity: WindowIdentity) -> Bool {
        if displayed[identity] != nil {
            displayed[identity] = image
            return true
        }
        ready[identity] = image
        return showSelected()
    }

    @discardableResult
    mutating func reveal() -> Bool {
        guard !revealed else { return false }
        revealed = true
        guard !ready.isEmpty else { return false }
        displayed.merge(ready) { _, ready in ready }
        ready.removeAll()
        return true
    }

    mutating func select(_ identity: WindowIdentity) -> Bool {
        selected = identity
        return showSelected()
    }

    func capturePriority(for visible: [WindowIdentity]) -> [WindowIdentity] {
        let candidates = [selected] + visible.filter { $0 != selected }
        return candidates.filter { displayed[$0] == nil } + candidates.filter { displayed[$0] != nil }
    }

    private mutating func showSelected() -> Bool {
        guard revealed, displayed[selected] == nil, let image = ready.removeValue(forKey: selected) else { return false }
        displayed[selected] = image
        return true
    }
}

struct SwitchPreviewRequest {
    let identity: WindowIdentity
    let pixelSize: CGSize
}

@MainActor
final class SwitchPreviewSession {
    private static let initialPreviewBatchDelay: Duration = .milliseconds(150)

    private let requests: [WindowIdentity: SwitchPreviewRequest]
    private let initial: [WindowIdentity]
    private let publish: ([WindowIdentity: CGImage]) -> Void
    private var batch: SwitchPreviewBatch<CGImage>
    private let cache: SharedSwitchPreviewCache?
    private var windows: [CGWindowID: SCWindow] = [:]
    private var preparation: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var activeCaptures = 0
    private var attempted: Set<WindowIdentity> = []
    private var readFromCache: Set<WindowIdentity> = []
    private var freshCaptures: Set<WindowIdentity> = []
    private var stopped = false
    private let logTiming = ProcessInfo.processInfo.environment["WINCH_PREVIEW_TIMING"] == "1"
    private var openedAt: ContinuousClock.Instant?

    init(
        requests: [SwitchPreviewRequest], initial: [WindowIdentity], selected: WindowIdentity,
        publish: @escaping ([WindowIdentity: CGImage]) -> Void
    ) {
        let byIdentity = Dictionary(uniqueKeysWithValues: requests.map { ($0.identity, $0) })
        let cache = try? SharedSwitchPreviewCache.openForLoginSession()
        let opening = Set(initial).union([selected])
        var cached: [WindowIdentity: CGImage] = [:]
        for (identity, data) in cache?.data(for: opening) ?? [:] {
            guard let request = byIdentity[identity] else { continue }
            cached[identity] = decodeSwitchPreview(data, fitting: request.pixelSize)
        }
        self.requests = byIdentity
        self.initial = initial
        self.publish = publish
        self.cache = cache
        readFromCache = opening
        batch = SwitchPreviewBatch(selected: selected, cached: cached)
    }

    var openingPreviews: [WindowIdentity: CGImage] { batch.displayed }

    func start() {
        let clock = ContinuousClock()
        let opened = clock.now
        let revealAt = opened + Self.initialPreviewBatchDelay
        if logTiming { openedAt = opened }
        trace("open cached=\(batch.displayed.count) visible=\(initial.count)")
        deadline = Task { [weak self] in
            try? await clock.sleep(until: revealAt)
            guard let self, !Task.isCancelled else { return }
            let displayedBefore = self.batch.displayed.count
            let changed = self.batch.reveal()
            self.trace("reveal added=\(self.batch.displayed.count - displayedBefore) captured=\(self.freshCaptures.count)")
            if changed { self.publish(self.batch.displayed) }
        }
        preparation = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            // ScreenCaptureKit can list hidden windows separately from onscreen
            // windows. Capture eligibility is still limited to the picker's IDs.
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
                !Task.isCancelled
            else {
                if !Task.isCancelled { self.trace("list_failed") }
                return
            }
            self.windows = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
            self.trace("window_list count=\(self.windows.count) offscreen=\(self.windows.values.filter { !$0.isOnScreen }.count)")
            self.scheduleCaptures()
        }
    }

    func select(_ identity: WindowIdentity) {
        guard !stopped else { return }
        if batch.select(identity) { publish(batch.displayed) }
        seedFromCache(identity)
        scheduleCaptures()
    }

    func stop() {
        stopped = true
        trace("close captured=\(freshCaptures.count) remaining=\(activeCaptures)")
        preparation?.cancel()
        deadline?.cancel()
    }

    private func seedFromCache(_ identity: WindowIdentity) {
        guard let cache, let request = requests[identity], readFromCache.insert(identity).inserted,
            !freshCaptures.contains(identity), let data = cache.data(for: identity)
        else { return }
        let size = request.pixelSize
        Task { [weak self] in
            let image = await Task.detached(priority: .userInitiated) { decodeSwitchPreview(data, fitting: size) }.value
            guard let self, !self.stopped, !self.freshCaptures.contains(identity), let image else { return }
            if self.batch.receive(image, for: identity) { self.publish(self.batch.displayed) }
        }
    }

    private func scheduleCaptures() {
        guard !stopped, !windows.isEmpty else { return }
        // The reveal deadline controls presentation. Keep filling the cache
        // for visible windows while the picker is open.
        let priority = batch.capturePriority(for: initial)
        for identity in priority {
            guard activeCaptures < 3 else { return }
            guard let request = requests[identity], let window = windows[identity.id],
                window.owningApplication?.processID == identity.pid, attempted.insert(identity).inserted
            else { continue }

            let wasVisible = batch.displayed[identity] != nil
            activeCaptures += 1
            Task { [weak self] in
                // Skip queued work on dismissal but let submitted screenshots finish.
                guard self?.stopped == false else { return }
                let jobStarted = ContinuousClock.now
                let image = await captureSwitchPreview(window, fitting: request.pixelSize)
                guard let self, !Task.isCancelled, !self.stopped else { return }
                self.activeCaptures -= 1
                self.trace(
                    "capture duration_ms=\(Self.milliseconds(since: jobStarted)) "
                        + "shown_at_start=\(wasVisible ? 1 : 0) offscreen=\(window.isOnScreen ? 0 : 1) ok=\(image == nil ? 0 : 1)"
                )
                if let image {
                    self.freshCaptures.insert(identity)
                    if self.batch.receive(image, for: identity) {
                        self.publish(self.batch.displayed)
                    }
                }
                self.scheduleCaptures()

                if let image, self.cache != nil {
                    let data = await Task.detached(priority: .utility) { encodeSwitchPreview(image) }.value
                    if let data, !self.stopped { self.cache?.save(data, for: identity) }
                }
            }
        }
    }

    private func trace(_ event: @autoclosure () -> String) {
        guard let openedAt else { return }
        let line =
            "winch-preview pid=\(ProcessInfo.processInfo.processIdentifier) elapsed_ms=\(Self.milliseconds(since: openedAt)) \(event())\n"
        FileHandle.standardError.write(Data(line.utf8))
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Int64 {
        let elapsed = start.duration(to: .now).components
        return elapsed.seconds * 1_000 + elapsed.attoseconds / 1_000_000_000_000_000
    }
}

// replayd can prompt again if the requesting process exits before it checks
// the screenshot's audit token. Keep the process alive only for submitted work.
@MainActor
final class SwitchCaptureDrain {
    static let shared = SwitchCaptureDrain()
    private(set) var pending = 0

    func begin() { pending += 1 }
    func end() { pending -= 1 }

    func waitForCompletion(timeout: Duration = .seconds(1)) {
        let deadline = ContinuousClock.now + timeout
        while pending > 0 && ContinuousClock.now < deadline {
            // ScreenCaptureKit's async continuations resume on the main actor.
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
        }
    }
}

@MainActor
private func captureSwitchPreview(_ window: SCWindow, fitting size: CGSize) async -> CGImage? {
    guard !Task.isCancelled, window.frame.width > 0, window.frame.height > 0 else { return nil }
    let filter = SCContentFilter(desktopIndependentWindow: window)
    let scale = min(size.width / window.frame.width, size.height / window.frame.height, CGFloat(filter.pointPixelScale))
    let configuration = SCStreamConfiguration()
    configuration.width = max(1, Int(window.frame.width * scale))
    configuration.height = max(1, Int(window.frame.height * scale))
    configuration.showsCursor = false
    configuration.ignoreShadowsSingleWindow = true
    SwitchCaptureDrain.shared.begin()
    defer { SwitchCaptureDrain.shared.end() }
    return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
}
