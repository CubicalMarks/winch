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
    #expect(migrated.data(for: first) == Data([1]))
    #expect(migrated.data(for: second) == Data([3]))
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
    #expect(reopened.data(for: first) == Data([3]))
    #expect(reopened.data(for: second) == Data([2]))
    #expect(reopened.data(for: reusedID) == nil)
    #expect(reopened.data(for: [first, second, reusedID]) == [first: Data([3]), second: Data([2])])

    for index in 3...UInt32(SharedSwitchPreviewCache.capacity + 1) {
        reopened.save(Data([4]), for: previewIdentity(index), now: base.addingTimeInterval(3 + Double(index) / 10))
    }
    #expect(cache.data(for: second) == nil)
    #expect(cache.data(for: first) == Data([3]))
    reopened.save(Data(repeating: 0, count: SharedSwitchPreviewCache.imageLimit + 1), for: first)
    #expect(cache.data(for: first) == Data([3]))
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
