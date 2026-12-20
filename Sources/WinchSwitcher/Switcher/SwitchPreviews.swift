import CoreGraphics
import Foundation
import ScreenCaptureKit
import Winch
import WinchOutput

@discardableResult
func requestSwitcherPreviewAccess() -> Int32 {
    if CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() { return 0 }
    return fail("Allow Screen Recording in System Settings to enable window previews.")
}

struct SwitchPreviewBatch<Image> {
    private var ready: [WindowIdentity: Image] = [:]
    private var revealed = false
    private(set) var displayed: [WindowIdentity: Image]
    var selected: WindowIdentity

    init(selected: WindowIdentity, cached: [WindowIdentity: Image] = [:]) {
        self.selected = selected
        displayed = cached
    }

    mutating func receive(_ image: Image, for identity: WindowIdentity) -> Bool {
        if revealed || displayed[identity] != nil {
            displayed[identity] = image
            return true
        }
        ready[identity] = image
        return false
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

    func hasPreview(_ id: WindowIdentity) -> Bool {
        displayed[id] != nil || ready[id] != nil
    }

    func capturePriority(for visible: [WindowIdentity]) -> [WindowIdentity] {
        let candidates = [selected] + visible.filter { $0 != selected }
        return candidates.filter { !hasPreview($0) } + candidates.filter(hasPreview)
    }
}

struct SwitchPreviewRequest {
    let identity: WindowIdentity
    let pixelSize: CGSize
    enum Visibility { case onScreen, otherDesktop, hiddenOrMinimized }
    var visibility: Visibility = .onScreen

    func shouldReuseCache(isFresh: Bool) -> Bool {
        isFresh || visibility != .onScreen
    }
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
    private var handled: Set<WindowIdentity> = []
    private var readFromCache: Set<WindowIdentity> = []
    private var captureCount = 0
    private var stopped = false
    private let logTiming = ProcessInfo.processInfo.environment["WINCH_PREVIEW_TIMING"] == "1"
    private var openedAt: ContinuousClock.Instant?

    init(
        requests: [SwitchPreviewRequest], initial: [WindowIdentity], selected: WindowIdentity,
        cache: SharedSwitchPreviewCache? = try? SharedSwitchPreviewCache.openForLoginSession(),
        publish: @escaping ([WindowIdentity: CGImage]) -> Void
    ) {
        let byIdentity = Dictionary(uniqueKeysWithValues: requests.map { ($0.identity, $0) })
        cache?.markForRefresh(Set(requests.filter { $0.visibility == .hiddenOrMinimized }.map(\.identity)))
        let opening = Set(initial).union([selected])
        var cached: [WindowIdentity: CGImage] = [:]
        for (identity, entry) in cache?.entries(for: opening) ?? [:] {
            guard let request = byIdentity[identity], let image = decodeSwitchPreview(entry.data, fitting: request.pixelSize) else {
                continue
            }
            cached[identity] = image
            if request.shouldReuseCache(isFresh: entry.isFresh) { handled.insert(identity) }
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
        scheduleCaptures()
        deadline = Task { [weak self] in
            try? await clock.sleep(until: revealAt)
            guard let self, !Task.isCancelled else { return }
            let displayedBefore = self.batch.displayed.count
            let changed = self.batch.reveal()
            self.trace("reveal added=\(self.batch.displayed.count - displayedBefore) captured=\(self.captureCount)")
            if changed { self.publish(self.batch.displayed) }
        }
    }

    private func prepareWindows() {
        guard preparation == nil else { return }
        // Include windows on other desktops. Only the picker's IDs are eligible for capture.
        preparation = Task.detached(priority: .userInitiated) { [weak self] in
            let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard !Task.isCancelled else { return }
            await self?.didListWindows(content)
        }
    }

    private func didListWindows(_ content: SCShareableContent?) {
        guard !stopped else { return }
        guard let content else {
            trace("list_failed")
            return
        }
        windows = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
        trace("window_list count=\(windows.count) offscreen=\(windows.values.filter { !$0.isOnScreen }.count)")
        scheduleCaptures()
    }

    func select(_ identity: WindowIdentity) {
        guard !stopped else { return }
        batch.selected = identity
        seedFromCache(identity)
        scheduleCaptures()
    }

    func stop() {
        stopped = true
        trace("close captured=\(captureCount) remaining=\(activeCaptures)")
        preparation?.cancel()
        deadline?.cancel()
    }

    private func seedFromCache(_ identity: WindowIdentity) {
        guard let cache, let request = requests[identity], readFromCache.insert(identity).inserted,
            let entry = cache.entry(for: identity),
            let image = decodeSwitchPreview(entry.data, fitting: request.pixelSize)
        else { return }
        if request.shouldReuseCache(isFresh: entry.isFresh) { handled.insert(identity) }
        if batch.receive(image, for: identity) { publish(batch.displayed) }
    }

    var pendingCaptures: [WindowIdentity] {
        batch.capturePriority(for: initial).filter { !handled.contains($0) && requests[$0] != nil }
    }

    private func scheduleCaptures() {
        guard !stopped else { return }
        let priority = pendingCaptures
        guard !priority.isEmpty else { return }
        guard !windows.isEmpty else {
            prepareWindows()
            return
        }
        for identity in priority {
            guard activeCaptures < 3 else { return }
            guard let request = requests[identity], let window = windows[identity.id],
                window.owningApplication?.processID == identity.pid
            else { continue }

            handled.insert(identity)
            // Hidden and minimized windows can also be off-screen on the current desktop.
            let provisional = !window.isOnScreen || request.visibility != .onScreen
            if provisional && batch.hasPreview(identity) { continue }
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
                    self.captureCount += 1
                    if self.batch.receive(image, for: identity) {
                        self.publish(self.batch.displayed)
                    }
                }
                self.scheduleCaptures()

                if let image, self.cache != nil {
                    let data = await Task.detached(priority: .utility) { encodeSwitchPreview(image) }.value
                    if let data, !self.stopped { self.cache?.save(data, for: identity, provisional: provisional) }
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
