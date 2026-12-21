import CoreGraphics
import Darwin
import Foundation
import Testing

@testable import Winch
@testable import WinchSwitcher

@Test @MainActor func switchCaptureDrainProcessesPendingCompletionsBeforeExit() {
    let drain = SwitchCaptureDrain()
    drain.begin()
    drain.begin()
    drain.end()
    RunLoop.main.perform {
        MainActor.assumeIsolated { drain.end() }
    }
    drain.waitForCompletion()
    #expect(drain.pending == 0)
}

@Test @MainActor func switchCaptureDrainAllowsExitWhenCaptureStalls() {
    let drain = SwitchCaptureDrain()
    drain.begin()
    drain.waitForCompletion(timeout: .zero)
    #expect(drain.pending == 1)
    drain.end()
}

@Test func switchPreviewBatchRevealsReadyImagesTogetherAndShowsLateCapturesWithoutSelection() {
    let first = previewIdentity(1)
    let second = previewIdentity(2)
    let late = previewIdentity(3)
    let later = previewIdentity(4)
    var batch = SwitchPreviewBatch(selected: first, cached: [first: "cached"])
    #expect(batch.displayed == [first: "cached"])

    let showedFresh = batch.receive("fresh", for: second)
    #expect(!showedFresh)
    #expect(batch.displayed == [first: "cached"])
    batch.reveal()
    #expect(batch.displayed == [first: "cached", second: "fresh"])

    let replacedVisible = batch.receive("newer", for: first)
    let showedLate = batch.receive("late", for: late)
    #expect(replacedVisible && showedLate)
    #expect(batch.selected == first)
    #expect(batch.displayed == [first: "newer", second: "fresh", late: "late"])

    batch.selected = later
    let showedAfterCapture = batch.receive("arrived after selection", for: later)
    #expect(showedAfterCapture)
    #expect(batch.displayed[later] == "arrived after selection")
}

@Test func newWindowGetsItsPreviewEvenWhenTheInitialBatchWasEmpty() {
    let selected = previewIdentity(1)
    let newWindow = previewIdentity(2)
    var batch = SwitchPreviewBatch(selected: selected, cached: [selected: "cached"])
    let changed = batch.reveal()
    #expect(!changed)
    let showed = batch.receive("first capture", for: newWindow)
    #expect(showed)
    #expect(batch.displayed[newWindow] == "first capture")
    #expect(batch.selected == selected)
}

@Test func missingPreviewPrecedesSelectedCachedPreviewAwaitingReveal() {
    let missing = previewIdentity(1)
    let selected = previewIdentity(2)
    var batch = SwitchPreviewBatch<String>(selected: selected)
    let displayed = batch.receive("stale", for: selected)
    #expect(!displayed)
    #expect(batch.capturePriority(for: [missing]) == [missing, selected])
    batch.reveal()
    #expect(batch.capturePriority(for: [missing]) == [missing, selected])
}

@Test func missingPreviewsKeepCapturePriorityAfterTheReveal() {
    let warm = previewIdentity(1)
    let cold = previewIdentity(2)
    let other = previewIdentity(3)
    let visible = [warm, other, cold]
    var batch = SwitchPreviewBatch(selected: warm, cached: [warm: "cached"])

    #expect(batch.capturePriority(for: visible) == [other, cold, warm])
    batch.reveal()
    #expect(batch.capturePriority(for: visible) == [other, cold, warm])
    batch.selected = cold
    #expect(batch.capturePriority(for: visible) == [cold, other, warm])

    let showedAfterCapture = batch.receive("fresh", for: cold)
    #expect(showedAfterCapture)
    #expect(batch.capturePriority(for: visible) == [other, cold, warm])
}

@Test func freshCapturesReplaceDisplayedPreviewsRegardlessOfResolution() throws {
    func image(width: Int, height: Int) throws -> CGImage {
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ))
        return try #require(context.makeImage())
    }

    let cached = try image(width: 640, height: 360)
    let sameSize = try image(width: 640, height: 360)
    let smaller = try image(width: 128, height: 72)
    let first = previewIdentity(1)
    let second = previewIdentity(2)
    var batch = SwitchPreviewBatch(selected: first, cached: [first: cached, second: cached])

    let early = batch.receive(sameSize, for: first)
    #expect(early && batch.displayed[first] === sameSize)
    batch.reveal()
    #expect(batch.displayed[first] === sameSize)
    let shrank = batch.receive(smaller, for: second)
    #expect(shrank && batch.displayed[second] === smaller)
    let grew = batch.receive(cached, for: second)
    #expect(grew && batch.displayed[second] === cached)

    var pending = SwitchPreviewBatch<CGImage>(selected: first)
    _ = pending.receive(cached, for: first)
    _ = pending.receive(sameSize, for: first)
    pending.reveal()
    #expect(pending.displayed[first] === sameSize)
}

@Test func largerPreviewCacheKeepsCompatibleCapturesFromTheOldRegion() throws {
    let token = UUID().uuidString.prefix(12)
    let oldName = "/wp-old-\(token)"
    let newName = "/wp-new-\(token)"
    defer {
        _ = shm_unlink(oldName)
        _ = shm_unlink(newName)
    }

    let first = previewIdentity(1)
    let second = previewIdentity(2)
    let old = try SharedSwitchPreviewCache(name: oldName)
    let existing = try SharedSwitchPreviewCache(name: newName)
    old.save(Data([1]), for: first, now: Date().addingTimeInterval(-300))
    old.save(Data([2]), for: second, now: Date().addingTimeInterval(-200))
    existing.save(Data([3]), for: second)

    let migrated = try SharedSwitchPreviewCache(name: newName, legacyName: oldName)
    #expect(migrated.entry(for: first)?.data == Data([1]))
    #expect(migrated.entry(for: second)?.data == Data([3]))
    #expect(throws: POSIXError.self) { try LoginSharedMemory(name: oldName, size: 1, create: false) }
}

@Test func previewCacheRetainsOldCapturesAcrossReopensAndEvictsByCaptureTime() throws {
    let name = "/winch-p-test-\(UUID().uuidString.prefix(12))"
    defer { _ = shm_unlink(name) }
    let base = Date().addingTimeInterval(-7 * 24 * 60 * 60)
    let first = previewIdentity(1)
    let second = previewIdentity(2)
    let reusedID = WindowIdentity(pid: first.pid, id: first.id, launchedAt: first.launchedAt.addingTimeInterval(1))

    let cache = try SharedSwitchPreviewCache(name: name)
    cache.save(Data([1]), for: first, now: base)
    cache.save(Data([2]), for: second, now: base.addingTimeInterval(1))
    cache.save(Data([3]), for: first, now: base.addingTimeInterval(2))

    let reopened = try SharedSwitchPreviewCache(name: name)
    #expect(reopened.entry(for: first)?.data == Data([3]))
    #expect(reopened.entry(for: second)?.data == Data([2]))
    #expect(reopened.entry(for: reusedID)?.data == nil)
    #expect(reopened.entries(for: [first, second, reusedID]).mapValues(\.data) == [first: Data([3]), second: Data([2])])

    for index in 3...UInt32(SharedSwitchPreviewCache.capacity + 1) {
        reopened.save(Data([4]), for: previewIdentity(index), now: base.addingTimeInterval(3 + Double(index) / 10))
    }
    #expect(cache.entry(for: second)?.data == nil)
    #expect(cache.entry(for: first)?.data == Data([3]))
    reopened.save(Data(repeating: 0, count: SharedSwitchPreviewCache.imageLimit + 1), for: first)
    #expect(cache.entry(for: first)?.data == Data([3]))
}

private func previewJPEG() throws -> Data {
    let context = try #require(
        CGContext(
            data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let image = try #require(context.makeImage())
    return try #require(encodeSwitchPreview(image))
}

@Test @MainActor func offscreenPreviewsAreCapturedOnceAndRefreshedOnReturn() throws {
    let name = "/winch-p-test-\(UUID().uuidString.prefix(12))"
    defer { _ = shm_unlink(name) }
    let cache = try SharedSwitchPreviewCache(name: name)
    let id = previewIdentity(1)
    let data = try previewJPEG()
    func session(_ visibility: SwitchPreviewRequest.Visibility) throws -> SwitchPreviewSession {
        let request = SwitchPreviewRequest(identity: id, pixelSize: CGSize(width: 32, height: 32), visibility: visibility)
        return SwitchPreviewSession(requests: [request], visible: [id], selected: id, cache: try SharedSwitchPreviewCache(name: name)) {
            _ in
        }
    }
    #expect(try session(.otherDesktop).pendingCaptures == [id])
    cache.save(data, for: id, provisional: true)
    let away = try session(.otherDesktop)
    #expect(away.openingPreviews[id] != nil)
    #expect(away.pendingCaptures.isEmpty)
    #expect(try session(.onScreen).pendingCaptures == [id])
    cache.save(data, for: id)
    #expect(try session(.otherDesktop).pendingCaptures.isEmpty)
    #expect(try session(.onScreen).pendingCaptures.isEmpty)
    let hidden = try session(.hiddenOrMinimized)
    #expect(hidden.pendingCaptures.isEmpty)
    #expect(hidden.openingPreviews[id] != nil)
    #expect(try session(.onScreen).pendingCaptures == [id])
}

@Test @MainActor func focusedAndRetitledWindowsRefreshBehindTheirCachedPreviews() throws {
    let name = "/winch-p-test-\(UUID().uuidString.prefix(12))"
    defer { _ = shm_unlink(name) }
    let cache = try SharedSwitchPreviewCache(name: name)
    let data = try previewJPEG()
    let selected = previewIdentity(1)
    let focused = previewIdentity(2)
    let changed = previewIdentity(3)
    let away = previewIdentity(4)
    let ids = [selected, focused, changed, away]
    let original = SwitchPreviewMetadata(title: "Original", size: CGSize(width: 800, height: 800))
    let renamed = SwitchPreviewMetadata(title: "New", size: CGSize(width: 800, height: 800))
    for id in ids { cache.save(data, for: id, metadata: original) }
    let requests = ids.map { id in
        SwitchPreviewRequest(
            identity: id, pixelSize: CGSize(width: 32, height: 32), visibility: id == away ? .otherDesktop : .onScreen,
            wasFocused: id == focused, metadata: id == changed || id == away ? renamed : original)
    }
    let session = SwitchPreviewSession(
        requests: requests, visible: ids, selected: selected, cache: try SharedSwitchPreviewCache(name: name)
    ) { _ in }
    #expect(Set(session.openingPreviews.keys) == Set(ids))
    #expect(session.pendingCaptures == [focused, changed])
    cache.save(data, for: changed, metadata: renamed)
    #expect(cache.entry(for: changed)?.metadata?.matches(renamed) == true)
}

@Test @MainActor func previewRefreshUsesWindowSizeAtCaptureEvenWhenAspectRatioIsUnchanged() throws {
    let name = "/winch-p-test-\(UUID().uuidString.prefix(12))"
    defer { _ = shm_unlink(name) }
    let cache = try SharedSwitchPreviewCache(name: name)
    let id = previewIdentity(1)
    func metadata(_ width: CGFloat, _ height: CGFloat) -> SwitchPreviewMetadata {
        SwitchPreviewMetadata(title: "Editor", size: CGSize(width: width, height: height))
    }
    cache.save(try previewJPEG(), for: id, metadata: metadata(1000, 1000))
    let reopened = try SharedSwitchPreviewCache(name: name)
    func session(_ width: CGFloat, _ height: CGFloat) -> SwitchPreviewSession {
        let request = SwitchPreviewRequest(identity: id, pixelSize: CGSize(width: 32, height: 32), metadata: metadata(width, height))
        return SwitchPreviewSession(requests: [request], visible: [id], selected: id, cache: reopened) { _ in }
    }
    #expect(session(1099, 1099).pendingCaptures.isEmpty)
    #expect(session(1100, 1000).pendingCaptures == [id])
    #expect(session(1000, 900).pendingCaptures == [id])
    let resized = session(1500, 1500)
    #expect(resized.openingPreviews[id] != nil)
    #expect(resized.pendingCaptures == [id])
}

@Test @MainActor func switcherRefreshesOnlyMissingStaleOrUnusablePreviews() throws {
    let name = "/winch-p-test-\(UUID().uuidString.prefix(12))"
    defer { _ = shm_unlink(name) }
    let cache = try SharedSwitchPreviewCache(name: name)
    let fresh = previewIdentity(1)
    let stale = previewIdentity(2)
    let missing = previewIdentity(3)
    let broken = previewIdentity(4)
    let resized = previewIdentity(5)
    let later = previewIdentity(6)
    let data = try previewJPEG()
    let now = Date()
    cache.save(data, for: stale, now: now.addingTimeInterval(-30))
    cache.save(data, for: fresh, now: now.addingTimeInterval(-29))
    let entries = cache.entries(for: [fresh, stale], now: now)
    #expect(entries[fresh]?.isFresh == true)
    #expect(entries[stale]?.isFresh == false)
    cache.save(data, for: fresh)
    cache.save(data, for: later)
    cache.save(data, for: resized)
    cache.save(Data([0]), for: broken)
    let visible = [fresh, stale, missing, broken, resized]
    let requests = (visible + [later]).map {
        SwitchPreviewRequest(identity: $0, pixelSize: CGSize(width: $0 == resized ? 64 : 32, height: 32))
    }
    let away = SwitchPreviewRequest(identity: stale, pixelSize: CGSize(width: 32, height: 32), visibility: .otherDesktop)
    let offscreen = SwitchPreviewSession(requests: [away], visible: [stale], selected: stale, cache: cache) { _ in }
    #expect(offscreen.pendingCaptures.isEmpty)
    let mixed = SwitchPreviewSession(requests: requests, visible: visible, selected: fresh, cache: cache) { _ in }
    #expect(Set(mixed.openingPreviews.keys) == [fresh, stale])
    #expect(mixed.pendingCaptures == [missing, broken, resized, stale])
    var published: [WindowIdentity: CGImage] = [:]
    let warm = SwitchPreviewSession(requests: requests, visible: [fresh], selected: fresh, cache: cache) { published = $0 }
    #expect(warm.pendingCaptures.isEmpty)
    warm.start()
    defer { warm.stop() }
    // A fully cached opening has no work left. Selection should publish without waiting for the timer.
    warm.select(later)
    #expect(published[later] != nil)
    #expect(warm.pendingCaptures.isEmpty)
}

@Test func cachedPreviewCompositesTransparentCornersAgainstTheDarkMatte() throws {
    let bounds = CGRect(x: 0, y: 0, width: 32, height: 32)
    let source = try #require(
        CGContext(
            data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
    source.clear(bounds)
    source.setFillColor(CGColor(gray: 1, alpha: 1))
    source.fill(bounds.insetBy(dx: 8, dy: 8))
    let image = try #require(source.makeImage())
    let jpeg = try #require(encodeSwitchPreview(image))
    let decoded = try #require(decodeSwitchPreview(jpeg, fitting: bounds.size))
    let result = try #require(
        CGContext(
            data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
    result.draw(decoded, in: bounds)
    let pixels = try #require(result.data).assumingMemoryBound(to: UInt8.self)
    #expect(pixels[0] < 60)
    #expect(pixels[16 * result.bytesPerRow + 16] > 230)
}

private func previewIdentity(_ id: UInt32) -> WindowIdentity {
    WindowIdentity(pid: 100, id: id, launchedAt: Date(timeIntervalSinceReferenceDate: 123))
}

@Test func previewReflowKeepsPendingImagesAndDropsRemovedOnes() {
    let first = previewIdentity(1)
    let removed = previewIdentity(2)
    let new = previewIdentity(3)
    var batch = SwitchPreviewBatch(selected: removed, cached: [removed: "old"])
    let immediate = batch.receive("pending", for: first)
    #expect(!immediate)
    batch.update(selected: first, keeping: [first, new], cached: [new: "cached"])
    #expect(batch.displayed == [new: "cached"])
    let changed = batch.reveal()
    #expect(changed)
    #expect(batch.displayed == [first: "pending", new: "cached"])
    batch.update(selected: new, keeping: [new], cached: [:])
    let visible = batch.receive("later", for: new)
    #expect(visible)
    #expect(batch.displayed == [new: "later"])
}

@Test @MainActor func reflowOnlyReadsNewPreviewEntries() throws {
    let name = "/winch-p-test-\(UUID().uuidString.prefix(12))"
    defer { _ = shm_unlink(name) }
    let cache = try SharedSwitchPreviewCache(name: name)
    let first = previewIdentity(1)
    let new = previewIdentity(2)
    let image = try previewJPEG()
    cache.save(image, for: first)
    let requests = [first, new].map { SwitchPreviewRequest(identity: $0, pixelSize: CGSize(width: 32, height: 32)) }
    var displayed: [WindowIdentity: CGImage] = [:]
    let session = SwitchPreviewSession(requests: [requests[0]], visible: [first], selected: first, cache: cache) { displayed = $0 }
    let original = try #require(session.openingPreviews[first])
    session.start()
    defer { session.stop() }
    cache.save(image, for: new)
    session.update(requests: requests, visible: [first, new], selected: new)
    #expect(displayed[first] === original)
    #expect(displayed[new] != nil)
    #expect(session.pendingCaptures.isEmpty)
    session.update(requests: [requests[1]], visible: [new], selected: new)
    #expect(displayed[first] == nil)
}

@Test func previewPrefetchFollowsVisibleWorkAndNeverDuplicatesSelection() {
    let selected = previewIdentity(1)
    let visible = previewIdentity(2)
    let next = previewIdentity(3)
    var batch = SwitchPreviewBatch<String>(selected: selected)
    let nearby = [selected, next]
    #expect(batch.capturePriority(for: [visible], prefetch: nearby) == [selected, visible])
    batch.reveal()
    #expect(batch.capturePriority(for: [visible], prefetch: nearby) == [selected, visible, next])
}

@Test @MainActor func scrollingKeepsLoadedPreviewsAndSkipsDistantRows() throws {
    let name = "/winch-p-test-\(UUID().uuidString.prefix(12))"
    defer { _ = shm_unlink(name) }
    let cache = try SharedSwitchPreviewCache(name: name)
    let ids = (1...5).map { previewIdentity(UInt32($0)) }
    let data = try previewJPEG()
    for id in ids { cache.save(data, for: id) }
    let requests = ids.map { SwitchPreviewRequest(identity: $0, pixelSize: CGSize(width: 32, height: 32)) }
    var displayed: [WindowIdentity: CGImage] = [:]
    let session = SwitchPreviewSession(requests: requests, visible: [ids[0]], selected: ids[0], cache: cache) { displayed = $0 }
    session.start()
    defer { session.stop() }
    session.setViewport(visible: [ids[2]], prefetch: [ids[1], ids[3]])
    #expect(Set(displayed.keys) == Set(ids.prefix(4)))
    let loaded = try #require(displayed[ids[2]])
    session.setViewport(visible: [ids[0]], prefetch: [ids[1]])
    session.setViewport(visible: [ids[3]], prefetch: [ids[2], ids[4]])
    #expect(displayed[ids[2]] === loaded)
    #expect(Set(displayed.keys) == Set(ids))
}

@Test @MainActor func previewSessionIgnoresUpdatesAfterStopping() {
    let id = previewIdentity(1)
    let request = SwitchPreviewRequest(identity: id, pixelSize: CGSize(width: 32, height: 32))
    var publications = 0
    let session = SwitchPreviewSession(requests: [request], visible: [id], selected: id, cache: nil) { _ in publications += 1 }
    #expect(publications == 0)
    session.stop()
    session.start()
    session.update(requests: [], visible: [], selected: id)
    #expect(publications == 0)
    #expect(session.pendingCaptures == [id])
}
