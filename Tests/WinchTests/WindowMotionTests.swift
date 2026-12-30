import CoreGraphics
import Foundation
import Testing

@testable import Winch

private func testMotion(_ milliseconds: Int, fps: Int = 60) -> WindowMotion {
    var motion = WindowMotion(milliseconds: milliseconds)
    motion.displayRate = { _ in fps }
    return motion
}

@Test(arguments: [-1.0, 1.0])
@MainActor
func motionEasesOutInBothDirectionsAndPreservesTheExactTarget(direction: Double) {
    let start = CGRect(x: 0, y: 0, width: 400, height: 300)
    let target = CGRect(x: 100.5 * direction, y: -100.5 * direction, width: 400 - 80 * direction, height: 300 + 80 * direction)
    var time = 0.0
    var frames: [CGRect] = []
    let motion = testMotion(100)
    let success = motion.apply(
        from: start, to: target, now: { time }, sleep: { time += $0 },
        write: { frame in
            frames.append(frame)
            return true
        })
    #expect(success)
    #expect(time <= 0.1)
    #expect(frames.last == target)
    #expect(frames.filter { $0 == target }.count == 1)
    #expect(frames.count >= 4)
    for (a, b) in zip([start] + frames, frames) {
        #expect((b.minX - a.minX) * direction > 0)
        #expect((b.minY - a.minY) * direction < 0)
        #expect((b.width - a.width) * direction <= 0)
        #expect((b.height - a.height) * direction >= 0)
    }
    // Cubic ease-out covers seven eighths of the distance by the midpoint.
    #expect(frames.contains { $0.width == 400 - 70 * direction })
}

@Test @MainActor
func positionOnlyMoveUsesStartingDisplayRate() {
    let start = CGRect(x: -600, y: 0, width: 400, height: 300)
    let target = start.offsetBy(dx: 1200, dy: 0)
    var motion = WindowMotion(milliseconds: 100)
    var lookups: [CGRect] = []
    motion.displayRate = { frame in
        lookups.append(frame)
        return frame.midX < 0 ? 120 : 60
    }
    var time = 0.0
    var writes: [Double] = []
    _ = motion.apply(
        from: start, to: target, now: { time }, sleep: { time += $0 },
        write: { _ in
            writes.append(time)
            return true
        })
    #expect(lookups == [start])
    #expect(writes.first == 1.0 / 120)
}

@Test(arguments: [0, 60, 120, 144])
@MainActor
func motionPacesWritesWithoutChangingDuration(fps: Int) {
    var time = 0.0
    var writes: [Double] = []
    let start = CGRect(x: 0, y: 0, width: 400, height: 300)
    let motion = testMotion(WindowMotion.defaultMilliseconds, fps: fps)
    _ = motion.apply(
        from: start, to: start.offsetBy(dx: 40_000, dy: 0),
        now: { time }, sleep: { time += $0 },
        write: { _ in
            writes.append(time)
            return true
        })
    let rate = Double(fps == 0 ? 60 : fps)
    #expect(writes.count == Int(ceil(rate / 10)))
    for (index, timestamp) in writes.enumerated() {
        let expected = min(Double(index + 1) / rate, 0.1)
        #expect(abs(timestamp - expected) < 1e-9)
    }
}

@Test
@MainActor
func motionSkipsFramesWhenAnAppRespondsSlowly() {
    var time = 0.0
    var frames: [CGRect] = []
    let target = CGRect(x: 500, y: 0, width: 50, height: 50)
    let motion = testMotion(80)
    _ = motion.apply(
        from: target.offsetBy(dx: -500, dy: 0), to: target, now: { time }, sleep: { time += $0 },
        write: { frame in
            frames.append(frame)
            time += 0.1
            return true
        })
    #expect(frames.count == 2)
    #expect(frames.last == target)
}

@Test
func onlyRepeatedStepsWaitBrieflyForTheGeometryLock() {
    #expect(WindowMotion.instant.lockWait == .zero)
    #expect(WindowMotion(milliseconds: 80).lockWait == .zero)
    #expect(WindowMotion(milliseconds: 80, repeating: true).lockWait == .milliseconds(16))
}

@Test
@MainActor
func instantReducedRepeatedAndSinglePointMovesNeverWait() {
    let start = CGRect(x: 0, y: 0, width: 400, height: 300)
    let animated = WindowMotion(milliseconds: 500)
    let repeated = WindowMotion(milliseconds: 500, repeating: true)
    let reduced = WindowMotion(milliseconds: 500, reduceMotion: true)
    for (motion, offset) in [(WindowMotion.instant, 100.0), (repeated, 100), (reduced, 100), (animated, -1), (animated, 1)] {
        let target = start.offsetBy(dx: offset, dy: 0)
        var frames: [CGRect] = []
        let result = motion.apply(
            from: start, to: target, sleep: { _ in Issue.record("Unexpected delay") },
            write: {
                frames.append($0)
                return true
            })
        #expect(result && frames == [target])
    }
}

@Test
@MainActor
func failedMotionRestoresTheOriginalFrame() {
    let start = CGRect(x: 0, y: 0, width: 400, height: 300)
    let target = start.offsetBy(dx: 120, dy: 0)
    var time = 0.0
    var frames: [CGRect] = []
    let motion = testMotion(80)
    let result = motion.apply(
        from: start, to: target, now: { time }, sleep: { time += $0 },
        write: { frame in
            frames.append(frame)
            return frame != target
        })
    #expect(!result)
    #expect(frames.count > 2)
    #expect(frames.suffix(2) == [target, start])
}

@Test(arguments: [-10.5, -10.0, 10.0, 10.5])
@MainActor
func smallMovesFinishOnTheFirstFrameThatRoundsToTheTarget(offset: Double) {
    let start = CGRect(x: 0, y: 0, width: 400, height: 300)
    let target = start.offsetBy(dx: offset, dy: 0)
    var time = 0.0
    var frames: [CGRect] = []
    let success = testMotion(500).apply(
        from: start, to: target, now: { time }, sleep: { time += $0 },
        write: {
            frames.append($0)
            return true
        })
    #expect(success && frames.last == target)
    #expect(time > 0.3 && time < 0.35)
    if abs(offset) == 10 { #expect(frames.count == 10) }
}

@Test
@MainActor
func rejectedFinalFrameUsesFallbackWithoutReplayingMotion() {
    let start = CGRect(x: 0, y: 0, width: 400, height: 300)
    let target = start.offsetBy(dx: 100, dy: 0)
    var time = 0.0
    var direct: [CGRect] = []
    var fallback: [CGRect] = []
    let motion = testMotion(80)
    let success = motion.apply(
        from: start, to: target, now: { time }, sleep: { time += $0 },
        setFrame: { frame in
            direct.append(frame)
            return frame != target
        },
        write: {
            fallback.append($0)
            return true
        })
    #expect(success)
    #expect(time <= 0.08)
    #expect(direct.count > 1)
    #expect(direct.last == target)
    #expect(!direct.contains(start))
    #expect(fallback == [target])
}
