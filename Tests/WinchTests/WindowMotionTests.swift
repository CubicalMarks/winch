import CoreGraphics
import Foundation
import Testing

@testable import Winch

@Test(arguments: [-1.0, 1.0])
func motionEasesOutInBothDirectionsAndPreservesTheExactTarget(direction: Double) {
    let start = CGRect(x: 0, y: 0, width: 400, height: 300)
    let target = CGRect(x: 100.5 * direction, y: -100.5 * direction, width: 400 - 80 * direction, height: 300 + 80 * direction)
    var time = 0.0
    var frames: [CGRect] = []
    let motion = WindowMotion(milliseconds: 100)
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

@Test func motionSkipsFramesWhenAnAppRespondsSlowly() {
    var time = 0.0
    var frames: [CGRect] = []
    let target = CGRect(x: 500, y: 0, width: 50, height: 50)
    let motion = WindowMotion(milliseconds: 80)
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

@Test func instantMotionAndRepeatedKeysNeverWait() {
    let target = CGRect(x: 100, y: 20, width: 300, height: 200)
    for motion in [
        WindowMotion.instant, WindowMotion(milliseconds: 500, repeating: true), WindowMotion(milliseconds: 500, reduceMotion: true),
    ] {
        var frames: [CGRect] = []
        let result = motion.apply(
            from: target.offsetBy(dx: 100, dy: 0), to: target, sleep: { _ in Issue.record("Unexpected delay") },
            write: {
                frames.append($0)
                return true
            })
        #expect(result)
        #expect(frames == [target])
    }
}

@Test func failedMotionRestoresTheOriginalFrame() {
    let start = CGRect(x: 0, y: 0, width: 400, height: 300)
    let target = start.offsetBy(dx: 120, dy: 0)
    var time = 0.0
    var frames: [CGRect] = []
    let motion = WindowMotion(milliseconds: 80)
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

@Test func onlyRepeatedStepsWaitBrieflyForTheGeometryLock() {
    #expect(WindowMotion.instant.lockWait == .zero)
    #expect(WindowMotion(milliseconds: 80).lockWait == .zero)
    #expect(WindowMotion(milliseconds: 80, repeating: true).lockWait == .milliseconds(16))
}

@Test(arguments: [-1.0, 1.0])
func singlePointChangesSkipTheTimer(direction: Double) {
    let start = CGRect(x: 0, y: 0, width: 400, height: 300)
    let target = start.offsetBy(dx: direction, dy: 0)
    var frames: [CGRect] = []
    let motion = WindowMotion(milliseconds: 500)
    let success = motion.apply(
        from: start, to: target, sleep: { _ in Issue.record("Unexpected delay") },
        write: {
            frames.append($0)
            return true
        })
    #expect(success)
    #expect(frames == [target])
}

@Test(arguments: [-1.0, 1.0])
func smallMovesFinishOnTheFirstFrameThatRoundsToTheTarget(direction: Double) {
    let start = CGRect(x: 0, y: 0, width: 400, height: 300)
    let target = start.offsetBy(dx: 10 * direction, dy: 0)
    var time = 0.0
    var frames: [CGRect] = []
    let motion = WindowMotion(milliseconds: 500)
    _ = motion.apply(
        from: start, to: target, now: { time }, sleep: { time += $0 },
        write: {
            frames.append($0)
            return true
        })
    #expect(time > 0.3 && time < 0.35)
    #expect(frames.last == target)
    #expect(frames.count == 10)
}

@Test(arguments: [-10.5, 10.5])
func fractionalMovesFinishWithoutWaitingForTheTimer(offset: Double) {
    let start = CGRect(x: 0, y: 0, width: 400, height: 300)
    let target = start.offsetBy(dx: offset, dy: 0)
    var time = 0.0
    var last = start
    let success = WindowMotion(milliseconds: 500).apply(
        from: start, to: target, now: { time }, sleep: { time += $0 },
        write: {
            last = $0
            return true
        })
    #expect(success)
    #expect(last == target)
    #expect(time > 0.3 && time < 0.35)
}

@Test func rejectedFinalFrameUsesFallbackWithoutReplayingMotion() {
    let start = CGRect(x: 0, y: 0, width: 400, height: 300)
    let target = start.offsetBy(dx: 100, dy: 0)
    var time = 0.0
    var direct: [CGRect] = []
    var fallback: [CGRect] = []
    let motion = WindowMotion(milliseconds: 80)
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
