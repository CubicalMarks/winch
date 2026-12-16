import AppKit
import Carbon.HIToolbox
import Darwin
import Foundation
import Testing
import XCTest

@testable import Winch

private let fixtureCount = 6
private let directoryKey = "WINCH_SWITCHER_TEST_DIRECTORY"
private let indexKey = "WINCH_SWITCHER_TEST_INDEX"

@Test(.enabled(if: ProcessInfo.processInfo.environment["WINCH_TEST_SWITCHER"] == "1"))
func switcherBackgroundLifecycle() throws {
    let files = FileManager.default
    let id = UUID().uuidString
    let directory = files.temporaryDirectory.appendingPathComponent("winch-switcher-test-\(id)", isDirectory: true)
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    var jobs: [String] = []
    defer {
        for job in jobs {
            try? launchctl(["remove", job])
        }
        try? files.removeItem(at: directory)
    }

    let bundle = Bundle(for: SwitcherFixtureTests.self).bundlePath
    do {
        for index in 0..<fixtureCount {
            let job = "local.winch.switcher-test.\(id).\(index)"
            try launchctl([
                "submit", "-l", job, "-o", directory.appendingPathComponent("output-\(index)").path,
                "-e", directory.appendingPathComponent("error-\(index)").path, "--",
                "/usr/bin/env", "\(directoryKey)=\(directory.path)", "\(indexKey)=\(index)",
                "/usr/bin/xcrun", "xctest", "-XCTest", "SwitcherFixtureTests/testBackgroundPicker", bundle,
            ])
            jobs.append(job)
        }
        let fixtures = (0..<fixtureCount).map { PickerFixture(directory: directory, index: $0) }
        try waitFor("Every background picker must reach the launch barrier.") {
            fixtures.allSatisfy { $0.exists("started") }
        }
        let pids = try fixtures.map { try $0.pid() }
        try fixtures[0].write("launch")

        try waitFor("Exactly one picker must open and all other launch attempts must exit.") {
            fixtures.filter { $0.exists("opened") }.count == 1
                && fixtures.filter { $0.exists("suppressed") }.count == fixtureCount - 1
                && pids.filter(isRunning).count == 1
        }
        let winner = try #require(fixtures.first { $0.exists("opened") })
        let winnerPID = try winner.pid()
        try #require(pids.filter(isRunning) == [winnerPID])
        try winner.write("dismiss")
        try waitFor("Escape must dismiss the picker and leave no fixture processes running.") {
            winner.exists("dismissed") && !pids.contains(where: isRunning)
        }
    } catch {
        for index in 0..<fixtureCount {
            for kind in ["output", "error"] {
                if let log = try? String(contentsOf: directory.appendingPathComponent("\(kind)-\(index)"), encoding: .utf8),
                    !log.isEmpty
                {
                    print("Picker fixture \(index) \(kind)\n\(log)")
                }
            }
        }
        throw error
    }
}

final class SwitcherFixtureTests: XCTestCase {
    func testBackgroundPicker() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let directory = environment[directoryKey], let index = environment[indexKey].flatMap(Int.init) else {
            throw XCTSkip("Run make test-switcher from a logged-in macOS desktop.")
        }
        let fixture = PickerFixture(directory: URL(fileURLWithPath: directory), index: index)
        try fixture.write("started", contents: String(getpid()))
        try waitFor("The parent did not release the launch barrier.") { fixture.exists("launch") }
        guard let lock = try acquireSwitcherLock(at: fixture.directory.appendingPathComponent("picker.lock").path) else {
            try fixture.write("suppressed")
            return
        }
        defer { close(lock) }
        try MainActor.assumeIsolated {
            try fixture.showPicker()
        }
    }
}

private struct PickerFixture: Sendable {
    let directory: URL
    let index: Int

    func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: path(name).path)
    }

    func write(_ name: String, contents: String = "") throws {
        try contents.write(to: path(name), atomically: true, encoding: .utf8)
    }

    func pid() throws -> pid_t {
        let value = try String(contentsOf: path("started"), encoding: .utf8)
        return try #require(pid_t(value))
    }

    private func path(_ name: String) -> URL {
        directory.appendingPathComponent(name == "launch" ? name : "\(name)-\(index)")
    }

    @MainActor
    func showPicker() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let screen = try #require(NSScreen.main)
        let candidate = SwitchCandidate(
            identity: WindowIdentity(pid: getpid(), id: 1, launchedAt: Date()),
            title: "Winch lifecycle test", applicationName: "Winch test", icon: nil
        )
        let picker = SwitchPanel(
            candidates: [candidate], initialIndex: 0, area: screen.visibleFrame, holdOption: false, showPreviews: false
        )
        let timer = Timer(timeInterval: 0.02, repeats: true) { timer in
            let sentEscape = MainActor.assumeIsolated {
                let visible = app.windows.filter(\.isVisible)
                guard visible.count == 1, let panel = visible.first, panel.isKeyWindow else { return false }
                if !exists("opened") {
                    do { try write("opened") } catch { XCTFail("Could not record the open picker. \(error)") }
                }
                guard exists("dismiss"),
                    let escape = NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                        context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
                        isARepeat: false, keyCode: UInt16(kVK_Escape)
                    )
                else { return false }
                app.postEvent(escape, atStart: false)
                return true
            }
            if sentEscape { timer.invalidate() }
        }
        RunLoop.main.add(timer, forMode: .common)
        defer { timer.invalidate() }
        let result = try picker.pick()
        try #require(result == nil)
        try #require(exists("dismiss") && !app.windows.contains(where: \.isVisible))
        try write("dismissed")
    }
}

private func waitFor(_ message: String, until condition: () -> Bool) throws {
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(10)
    while !condition() {
        try #require(clock.now < deadline, Comment(rawValue: message))
        Thread.sleep(forTimeInterval: 0.02)
    }
}

private func isRunning(_ pid: pid_t) -> Bool {
    kill(pid, 0) == 0 || errno != ESRCH
}

private func launchctl(_ arguments: [String]) throws {
    let command = Process()
    command.executableURL = URL(fileURLWithPath: "/bin/launchctl")
    command.arguments = arguments
    try command.run()
    command.waitUntilExit()
    try #require(command.terminationStatus == 0)
}
