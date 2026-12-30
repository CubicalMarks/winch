import CoreGraphics
import Foundation

package struct WindowMotion {
    package static let defaultMilliseconds = 100
    package static let instant = WindowMotion(milliseconds: 0)
    let lockWait: Duration
    private let seconds: TimeInterval
    var animated: Bool { seconds > 0 }

    package init(milliseconds: Int, repeating: Bool = false, reduceMotion: Bool = false) {
        lockWait = repeating ? .milliseconds(16) : .zero
        seconds = repeating || reduceMotion ? 0 : Double(milliseconds) / 1000
    }

    var displayRate: @MainActor @Sendable (CGRect) -> Int = { frame in
        let screens = Desktop.screensWithIDs()
        guard let index = displayIndex(for: frame, in: screens.map(\.bounds)) else { return 0 }
        return screens[index].screen.maximumFramesPerSecond
    }

    // Sample elapsed time rather than queuing frames when an app answers slowly.
    @MainActor
    package func apply(
        from start: CGRect, to target: CGRect,
        now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        sleep: (TimeInterval) -> Void = Thread.sleep(forTimeInterval:),
        setFrame: ((CGRect) -> Bool)? = nil,
        write: (CGRect) -> Bool
    ) -> Bool {
        // Switch to separate size and position writes on the first rejected frame.
        var direct = setFrame
        func applyFrame(_ frame: CGRect) -> Bool {
            if direct?(frame) == true { return true }
            direct = nil
            return write(frame)
        }

        guard start != target else { return applyFrame(target) }
        var previous = start
        let distance = max(
            abs(target.minX - start.minX), abs(target.minY - start.minY),
            abs(target.width - start.width), abs(target.height - start.height))
        if distance > 1 {
            animate(from: start, now: now, sleep: sleep) { progress in
                let frame = Self.interpolate(start, target, progress)
                if frame == target { return false }
                if frame == previous { return true }
                previous = frame
                return applyFrame(frame)
            }
        }
        if applyFrame(target) { return true }
        // A separate size or position write may already have changed the window.
        if setFrame?(start) != true { _ = write(start) }
        return false
    }

    static func interpolate(_ start: CGRect, _ target: CGRect, _ eased: CGFloat) -> CGRect {
        func point(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
            let delta = b - a
            let step = delta * eased
            return abs(delta - step) < 0.5 ? b : a + step.rounded()
        }
        return CGRect(
            x: point(start.minX, target.minX), y: point(start.minY, target.minY),
            width: point(start.width, target.width), height: point(start.height, target.height))
    }

    @MainActor
    func animate(
        from start: CGRect,
        now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        sleep: (TimeInterval) -> Void = Thread.sleep(forTimeInterval:),
        step: (CGFloat) -> Bool
    ) {
        guard animated else { return }
        let framesPerSecond = displayRate(start)
        let interval = 1.0 / Double(framesPerSecond > 0 ? framesPerSecond : 60)
        let began = now()
        while true {
            let elapsed = now() - began
            guard elapsed < seconds else { break }
            let remaining = 1 - elapsed / seconds
            guard step(1 - remaining * remaining * remaining) else { break }
            let delay = began + min(seconds, elapsed + interval) - now()
            if delay > 0 { sleep(delay) }
        }
    }
}
