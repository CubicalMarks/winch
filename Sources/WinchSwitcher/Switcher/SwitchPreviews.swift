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
    private(set) var revealed = false
    private(set) var displayed: [WindowIdentity: Image]
    var selected: WindowIdentity

    init(selected: WindowIdentity, cached: [WindowIdentity: Image] = [:]) {
        self.selected = selected
        displayed = cached
    }

    mutating func update(selected: WindowIdentity, keeping ids: Set<WindowIdentity>, cached: [WindowIdentity: Image]) {
        self.selected = selected
        ready = ready.filter { ids.contains($0.key) }
        displayed = displayed.filter { ids.contains($0.key) }
        displayed.merge(cached) { current, _ in current }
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

    func capturePriority(
        for visible: [WindowIdentity], prefetch: [WindowIdentity] = [], focused: WindowIdentity? = nil,
        isOtherDesktop: (WindowIdentity) -> Bool = { _ in false }
    ) -> [WindowIdentity] {
        let candidates = [selected] + visible.filter { $0 != selected }
        var priority = candidates.filter { !hasPreview($0) } + candidates.filter(hasPreview)
        if let focused, visible.contains(focused) {
            priority.removeAll { $0 == focused }
            priority.insert(focused, at: 0)
        }
        func activeSpaceFirst(_ ids: [WindowIdentity]) -> [WindowIdentity] {
            var current: [WindowIdentity] = []
            var other: [WindowIdentity] = []
            for id in ids {
                if isOtherDesktop(id) { other.append(id) } else { current.append(id) }
            }
            return current + other
        }

        // Prefetch must never jump ahead of a visible card on another Space.
        let cards = activeSpaceFirst(priority)
        guard revealed, !prefetch.isEmpty else { return cards }
        return cards + activeSpaceFirst(prefetch.filter { $0 != selected })
    }
}

struct SwitchPreviewRequest {
    let identity: WindowIdentity
    let pixelSize: CGSize
    enum Visibility { case onScreen, otherDesktop, hiddenOrMinimized }
    var visibility: Visibility = .onScreen

    var wasFocused = false
}

@MainActor
final class SwitchPreviewSession {
    private static let maximumConcurrentCaptures = 3
    private static let initialPreviewBatchDelay: Duration = .milliseconds(100)

    private var requests: [WindowIdentity: SwitchPreviewRequest] = [:]
    private var focused: WindowIdentity?
    private var visible: [WindowIdentity] = []
    private var prefetch: [WindowIdentity] = []
    private let publish: ([WindowIdentity: CGImage]) -> Void
    private var batch: SwitchPreviewBatch<CGImage>
    private let cache: SharedSwitchPreviewCache?
    private var windows: [CGWindowID: SCWindow] = [:]
    private var listedFor: Set<WindowIdentity> = []
    private var preparation: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var activeCaptures = 0
    private var handled: Set<WindowIdentity> = []
    private var readFromCache: Set<WindowIdentity> = []
    private var captureCount = 0
    private enum State { case ready, running, stopped }
    private var state = State.ready
    private let timing = ProcessInfo.processInfo.environment["WINCH_PREVIEW_TIMING"]
    private var openedAt: ContinuousClock.Instant?

    init(
        requests: [SwitchPreviewRequest], visible: [WindowIdentity], prefetch: [WindowIdentity] = [], selected: WindowIdentity,
        cache: SharedSwitchPreviewCache? = try? SharedSwitchPreviewCache.openForLoginSession(),
        publish: @escaping ([WindowIdentity: CGImage]) -> Void
    ) {
        self.publish = publish
        self.cache = cache
        batch = SwitchPreviewBatch(selected: selected)
        update(requests: requests, visible: visible, prefetch: prefetch, selected: selected)
    }

    func update(requests: [SwitchPreviewRequest], visible: [WindowIdentity], prefetch: [WindowIdentity] = [], selected: WindowIdentity) {
        guard state != .stopped else { return }
        let hidden = requests.filter { $0.visibility == .hiddenOrMinimized && self.requests[$0.identity] == nil }
        cache?.markForRefresh(Set(hidden.map(\.identity)))
        focused = requests.first(where: \.wasFocused)?.identity
        self.requests = Dictionary(uniqueKeysWithValues: requests.map { ($0.identity, $0) })
        self.visible = visible
        self.prefetch = prefetch
        let cached = cachedImages(for: visible + prefetch + [selected])
        batch.update(selected: selected, keeping: Set(self.requests.keys), cached: cached)
        guard state == .running else { return }
        publish(batch.displayed)
        scheduleCaptures()
    }

    var openingPreviews: [WindowIdentity: CGImage] { batch.displayed }

    func start() {
        guard state == .ready else { return }
        state = .running
        let clock = ContinuousClock()
        let opened = clock.now
        let revealAt = opened + Self.initialPreviewBatchDelay
        if timing == "1" || timing == "cold" { openedAt = opened }
        trace("open cached=\(batch.displayed.count) visible=\(visible.count)")
        deadline = Task { [weak self] in
            try? await clock.sleep(until: revealAt)
            guard let self, !Task.isCancelled else { return }
            self.reveal()
        }
        scheduleCaptures()
    }

    private func reveal() {
        guard !batch.revealed else { return }
        deadline?.cancel()
        let before = batch.displayed.count
        if batch.reveal() {
            trace("reveal added=\(batch.displayed.count - before) captured=\(captureCount)")
            publish(batch.displayed)
        }
        if !prefetch.isEmpty { scheduleCaptures() }
    }

    private func prepareWindows() {
        guard preparation == nil else { return }
        listedFor = Set(requests.keys)
        // Include windows on other desktops. Only the picker's IDs are eligible for capture.
        preparation = Task.detached(priority: .userInitiated) { [weak self] in
            let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard !Task.isCancelled else { return }
            await self?.didListWindows(content)
        }
    }

    private func didListWindows(_ content: SCShareableContent?) {
        guard state == .running else { return }
        preparation = nil
        guard let content, !content.windows.isEmpty else {
            trace("list_failed")
            reveal()
            return
        }
        windows = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
        trace("window_list count=\(windows.count) offscreen=\(windows.values.filter { !$0.isOnScreen }.count)")
        scheduleCaptures()
    }

    func setViewport(visible: [WindowIdentity], prefetch: [WindowIdentity]) {
        guard state == .running, self.visible != visible || self.prefetch != prefetch else { return }
        self.visible = visible
        self.prefetch = prefetch
        seedFromCache(visible + prefetch)
        scheduleCaptures()
    }

    func select(_ identity: WindowIdentity) {
        guard state == .running else { return }
        batch.selected = identity
        seedFromCache([identity])
        scheduleCaptures()
    }

    func stop() {
        guard state != .stopped else { return }
        state = .stopped
        trace("close captured=\(captureCount) remaining=\(activeCaptures)")
        preparation?.cancel()
        deadline?.cancel()
    }

    private func cachedImages(for identities: [WindowIdentity]) -> [WindowIdentity: CGImage] {
        if timing == "cold" { return [:] }
        let unread = Set(identities).subtracting(readFromCache)
        readFromCache.formUnion(unread)
        var cached: [WindowIdentity: CGImage] = [:]
        for (identity, entry) in cache?.entries(for: unread) ?? [:] {
            guard let request = requests[identity] else { continue }
            let decoded = decodeSwitchPreview(entry.data, fitting: request.pixelSize)
            guard let image = usablePreview(decoded, provisional: entry.provisional) else { continue }
            cached[identity] = image
            switch request.visibility {
            case .onScreen where entry.provisional: break
            case .hiddenOrMinimized: handled.insert(identity)
            default: if entry.fresh { handled.insert(identity) }
            }
        }
        return cached
    }

    private func seedFromCache(_ identities: [WindowIdentity]) {
        var changed = false
        for (identity, image) in cachedImages(for: identities) {
            if batch.receive(image, for: identity) { changed = true }
        }
        if changed { publish(batch.displayed) }
    }

    var pendingCaptures: [WindowIdentity] {
        batch.capturePriority(
            for: visible, prefetch: prefetch, focused: focused, isOtherDesktop: { requests[$0]?.visibility == .otherDesktop }
        ).filter {
            !handled.contains($0) && requests[$0] != nil
        }
    }

    private func scheduleCaptures() {
        guard state == .running else { return }
        let priority = pendingCaptures
        // Only refresh the window list for a newly recovered window that actually needs a capture.
        if priority.contains(where: { windows[$0.id] == nil && !listedFor.contains($0) }) {
            prepareWindows()
        }
        for identity in priority {
            guard activeCaptures < Self.maximumConcurrentCaptures else { return }
            guard let request = requests[identity], let window = windows[identity.id],
                window.owningApplication?.processID == identity.pid
            else { continue }

            handled.insert(identity)
            // Hidden and minimized windows can also be off-screen on the current desktop.
            let provisional = !window.isOnScreen || request.visibility != .onScreen
            if provisional && request.visibility != .otherDesktop && batch.hasPreview(identity) { continue }
            let wasVisible = batch.displayed[identity] != nil
            activeCaptures += 1
            Task { [weak self] in
                // Skip queued work on dismissal but let submitted screenshots finish.
                guard self?.state == .running else { return }
                let jobStarted = ContinuousClock.now
                let capture = await captureSwitchPreview(window, fitting: request.pixelSize)
                guard let self, !Task.isCancelled, self.state == .running else { return }
                let image = usablePreview(capture, provisional: provisional)
                self.activeCaptures -= 1
                self.trace(
                    "capture duration_ms=\(Self.milliseconds(since: jobStarted)) "
                        + "shown_at_start=\(wasVisible ? 1 : 0) offscreen=\(window.isOnScreen ? 0 : 1) ok=\(image == nil ? 0 : 1)"
                )
                guard self.requests[identity] != nil else {
                    self.scheduleCaptures()
                    return
                }
                if let image {
                    self.captureCount += 1
                    if self.batch.receive(image, for: identity) {
                        self.publish(self.batch.displayed)
                    }
                }
                self.scheduleCaptures()

                if let image, self.cache != nil {
                    let data = await Task.detached(priority: .utility) { encodeSwitchPreview(image) }.value
                    if let data, self.state == .running {
                        self.cache?.save(data, for: identity, provisional: provisional)
                    }
                }
            }
        }
        // All eligible work has been submitted. Don't wait for the deadline if it is already done.
        if activeCaptures == 0 && preparation == nil { reveal() }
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

// Off-screen captures can return a uniform placeholder. Check for detail
// at low resolution, allowing for minor compression noise.
func usablePreview(_ image: CGImage?, provisional: Bool) -> CGImage? {
    guard provisional, let image else { return image }
    let side = 32
    var samples = [UInt8](repeating: 0, count: side * side)
    return samples.withUnsafeMutableBytes { pixels in
        guard
            let context = CGContext(
                data: pixels.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return image }
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        context.setFillColor(switchPreviewMatte)
        context.fill(bounds)
        context.draw(image, in: bounds)
        // Rounded corners expose the matte even on a blank window.
        let compressionNoiseLimit: UInt8 = 3
        let corner = 4
        var low = UInt8.max
        var high = UInt8.min
        for y in 0..<side {
            let inset = y < corner || y >= side - corner ? corner : 0
            for x in inset..<(side - inset) {
                let value = pixels[y * side + x]
                low = min(low, value)
                high = max(high, value)
                if high - low > compressionNoiseLimit { return image }
            }
        }
        return nil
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
