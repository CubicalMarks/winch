import AppKit
import Carbon.HIToolbox
import Darwin
import Foundation
import Testing
import XCTest

@testable import Winch
@testable import WinchSwitcher

private let fixtureCount = 6
private let directoryKey = "WINCH_SWITCHER_TEST_DIRECTORY"
private let indexKey = "WINCH_SWITCHER_TEST_INDEX"
private let dismissalKey = "WINCH_SWITCHER_TEST_DISMISSAL"
private let showPanelKey = "WINCH_SWITCHER_TEST_VISIBLE"

enum SwitcherDismissal: String, CaseIterable {
    case escape
    case search
    case commandSearch
    case optionSearch
    case optionAlias
    case releaseEvent
    case releasePoll
    case releaseDuringStartup
    case releaseEventDuringHandoff

    var hold: SwitchHold? {
        switch self {
        case .escape, .search: nil
        case .optionSearch, .optionAlias: .option
        default: .command
        }
    }

    var searches: Bool { self == .search || self == .commandSearch || self == .optionSearch }
}

private let lifecycleCases = SwitcherDismissal.allCases.filter {
    (!$0.searches && $0 != .optionAlias) || ProcessInfo.processInfo.environment[showPanelKey] == "1"
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["WINCH_TEST_SWITCHER"] == "1"), .serialized, arguments: lifecycleCases)
func switcherBackgroundLifecycle(dismissal: SwitcherDismissal) throws {
    let files = FileManager.default
    let id = UUID().uuidString
    let directory = files.temporaryDirectory.appendingPathComponent("w-\(id.prefix(8))", isDirectory: true)
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    var jobs: [String] = []
    defer {
        if let failure = try? String(contentsOf: directory.appendingPathComponent("failure"), encoding: .utf8) {
            Issue.record("Picker fixture failed: \(failure)")
        }
        for job in jobs {
            try? launchctl(["remove", job])
        }
        try? files.removeItem(at: directory)
    }

    let bundle = Bundle(for: SwitcherFixtureTests.self).bundlePath
    let showPanel = ProcessInfo.processInfo.environment[showPanelKey] == "1"
    func submit(_ index: Int) throws {
        let job = "local.winch.switcher-test.\(id).\(index)"
        try launchctl([
            "submit", "-l", job, "-o", directory.appendingPathComponent("output-\(index)").path,
            "-e", directory.appendingPathComponent("error-\(index)").path, "--",
            "/usr/bin/env", "\(directoryKey)=\(directory.path)", "\(indexKey)=\(index)",
            "\(dismissalKey)=\(dismissal.rawValue)", "\(showPanelKey)=\(showPanel ? 1 : 0)",
            "/usr/bin/xcrun", "xctest", "-XCTest", "SwitcherFixtureTests/testBackgroundPicker", bundle,
        ])
        jobs.append(job)
    }

    let livePressCount = dismissal.hold == nil ? 0 : 2
    let followupIndex = fixtureCount + livePressCount
    do {
        for index in 0..<fixtureCount { try submit(index) }
        let fixtures = (0..<fixtureCount).map { PickerFixture(directory: directory, index: $0) }
        try waitFor("Every background picker must reach the launch barrier.") {
            fixtures.allSatisfy { $0.exists("started") }
        }
        var pids = try fixtures.map { try $0.pid() }
        try fixtures[0].write("launch")

        try waitFor("Exactly one launch must survive the startup burst.") {
            fixtures.filter { $0.exists("forwarded") }.count == fixtureCount - 1
                && pids.filter(isRunning).count == 1
        }
        if dismissal.hold != nil {
            try #require(!fixtures.contains { $0.exists("opened") })
            try fixtures[0].write("present")
        }
        if dismissal == .releaseDuringStartup {
            try waitFor("The startup release must commit without presenting.") { !pids.contains(where: isRunning) }
            let winner = try #require(fixtures.first { $0.exists("dismissed") })
            #expect(try winner.read("dismissed") == String(2 + fixtureCount - 1))
            #expect(!files.fileExists(atPath: directory.appendingPathComponent("picker.lock.sock").path))
            return
        }
        try waitFor("Exactly one picker must open.") { fixtures.filter { $0.exists("opened") }.count == 1 }
        let winner = try #require(fixtures.first { $0.exists("opened") })
        #expect(try winner.read("opened") == "ready", "The panel must keep its requested frame and presentation mode and skip animations.")
        let winnerPID = try winner.pid()
        try #require(pids.filter(isRunning) == [winnerPID])

        for index in fixtureCount..<(fixtureCount + livePressCount) {
            try submit(index)
            let fixture = PickerFixture(directory: directory, index: index)
            try waitFor("A repeat while the picker is open must be forwarded.") { fixture.exists("forwarded") }
            pids.append(try fixture.pid())
        }
        try waitFor("Only the picker must remain before dismissal.") { pids.filter(isRunning) == [winnerPID] }
        let heldSelection = 2 + fixtureCount - 1 + livePressCount
        let expected = dismissal.searches ? 7 : dismissal.hold == nil ? 0 : heldSelection + (dismissal == .optionAlias ? 1 : 0)
        if dismissal.hold != nil {
            try waitFor("The socket must advance the selection before Command is released.") {
                (try? winner.read("selection")) == String(heldSelection)
            }
        }
        try winner.write("dismiss")
        if dismissal == .releaseEventDuringHandoff {
            try waitFor("Releasing Command must start the focus handoff.") { winner.exists("handoff") }
            #expect(try winner.read("handoff") == String(expected))
            try #require(isRunning(winnerPID))
            #expect(!files.fileExists(atPath: directory.appendingPathComponent("picker.lock.sock").path))
            let fresh = PickerFixture(directory: directory, index: followupIndex)
            try submit(followupIndex)
            try waitFor("A fresh Command–Tab must arrive while the previous handoff is pending.") { fresh.exists("launching") }
            pids.append(try fresh.pid())
            #expect(!fresh.exists("opened"))
            #expect(!fresh.exists("forwarded"))
            try winner.write("finish-handoff")
            try waitFor("The fresh Command–Tab must open a new picker after the handoff.") {
                fresh.exists("opened") || fresh.exists("forwarded")
            }
            try #require(fresh.exists("opened"))
            #expect(try fresh.read("opened") == "ready")
            try fresh.write("dismiss")
            try waitFor("The fresh picker must commit when Command is released.") { fresh.exists("dismissed") }
            #expect(try fresh.read("dismissed") == "2")
        }

        try waitFor("Dismissing the picker must record its selection.") { winner.exists("dismissed") }
        #expect(try winner.read("dismissed") == String(expected))
        try waitFor("Dismissing the picker must leave no fixture processes running.") {
            !pids.contains(where: isRunning)
        }
        #expect(!files.fileExists(atPath: directory.appendingPathComponent("picker.lock.sock").path))
    } catch {
        for index in 0...followupIndex {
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
    // launchctl runs these assertions in another process. Report them to the parent test.
    override func record(_ issue: XCTIssue) {
        super.record(issue)
        if let directory = ProcessInfo.processInfo.environment[directoryKey] {
            try? issue.compactDescription.write(toFile: directory + "/failure", atomically: true, encoding: .utf8)
        }
    }

    func testBackgroundPicker() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let directory = environment[directoryKey], let index = environment[indexKey].flatMap(Int.init),
            let dismissal = environment[dismissalKey].flatMap(SwitcherDismissal.init(rawValue:))
        else {
            throw XCTSkip("Run make test-switcher from a logged-in macOS desktop.")
        }
        let fixture = PickerFixture(directory: URL(fileURLWithPath: directory), index: index)
        let hold = dismissal.hold
        try fixture.write("started", contents: String(getpid()))
        try waitFor("The parent did not release the launch barrier.") { fixture.exists("launch") }
        try fixture.write("launching")
        try MainActor.assumeIsolated {
            var opened = false
            try withSwitcherLaunch(hold: hold, lockPath: fixture.directory.appendingPathComponent("picker.lock").path) {
                (socket)
                    throws(WinchError) in
                opened = true
                do {
                    if hold != nil {
                        try waitFor("The startup burst did not finish.") { fixture.exists("present") }
                    }
                    try fixture.showPicker(dismissal: dismissal, socket: socket, showPanel: environment[showPanelKey] == "1")
                } catch {
                    throw WinchError(String(describing: error))
                }
            }
            if !opened { try fixture.write("forwarded") }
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
        let value = try read("started")
        return try #require(pid_t(value))
    }

    func read(_ name: String) throws -> String {
        try String(contentsOf: path(name), encoding: .utf8)
    }

    private func path(_ name: String) -> URL {
        directory.appendingPathComponent(["launch", "present"].contains(name) ? name : "\(name)-\(index)")
    }

    @MainActor
    func showPicker(dismissal: SwitcherDismissal, socket: SwitchCycleSocket?, showPanel: Bool) throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let screen = try #require(NSScreen.main)
        let style: SwitchStyle = dismissal == .search ? .list : .thumbnails
        let candidates = (1...(dismissal == .search ? 100 : 10)).map { index in
            SwitchCandidate(
                identity: WindowIdentity(pid: getpid(), id: CGWindowID(index), launchedAt: Date()),
                title: dismissal == .search && index >= 7 ? "7 Test window \(index)" : "Test window \(index)",
                applicationName: "Winch test", icon: nil, size: CGSize(width: 1280, height: 720)
            )
        }
        let fadeDuration: TimeInterval = dismissal == .releaseEventDuringHandoff ? 0.12 : 0
        let picker = SwitchPanel(
            candidates: candidates, initialOffset: dismissal.hold == nil ? 0 : 1, area: screen.visibleFrame,
            hold: dismissal.hold, showPreviews: false, fadeDuration: fadeDuration, cycles: socket, style: style
        )
        if dismissal == .releaseDuringStartup {
            var held = true
            var handoffs: [CGWindowID] = []
            let result = try picker.pick(
                modifierFlags: {
                    defer { held = false }
                    return held ? [.command] : []
                },
                showPanel: true,
                onSelection: { handoffs.append($0.identity.id) }
            )
            try #require(picker.panel.contentView?.subviews.isEmpty == true)
            try #require(handoffs == (result.map { [$0.identity.id] } ?? []))
            try write("dismissed", contents: String(result?.identity.id ?? 0))
            return
        }
        let panel = picker.panel
        let expectedFrame = SwitchPanelLayout(
            area: screen.visibleFrame, windows: candidates.map(\.size), thumbnailWidth: nil, style: style
        ).frame
        var observedSelection: Int?
        enum AliasStep { case open, emptyReturn, reopen, cancel, confirm }
        var aliasStep = AliasStep.open
        var typedSearch = false
        var sentSearchTrigger = false
        var releasedSearchModifier = false
        var initialScrollY: CGFloat?
        let timer = Timer(timeInterval: 0.02, repeats: true) { timer in
            let sentDismissal = MainActor.assumeIsolated {
                @MainActor func scrollView(in view: NSView) -> NSScrollView? {
                    if let scroll = view as? NSScrollView { return scroll }
                    return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
                }
                @MainActor func post(
                    _ key: Int, characters: String, type: NSEvent.EventType = .keyDown, flags: NSEvent.ModifierFlags = []
                ) {
                    guard
                        let event = NSEvent.keyEvent(
                            with: type, location: .zero, modifierFlags: flags, timestamp: 0,
                            windowNumber: app.keyWindow?.windowNumber ?? panel.windowNumber, context: nil,
                            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(key)
                        )
                    else { return }
                    app.postEvent(event, atStart: false)
                }
                let visible = app.windows.filter(\.isVisible)
                let editingAlias = app.keyWindow?.contentView is AliasEditor && app.keyWindow?.parent === panel
                guard app.isRunning, !showPanel || panel.isKeyWindow || editingAlias else { return false }
                if !exists("opened") {
                    let presentationMatches = showPanel ? visible.count == 1 && visible.first === panel : visible.isEmpty
                    if showPanel {
                        let search = panel.contentView?.subviews.first { $0 is NSSearchField }
                        if dismissal.hold == nil {
                            XCTAssertGreaterThanOrEqual(search?.frame.minY ?? 0, 12, "The search field needs room above the panel edge.")
                        } else {
                            XCTAssertNil(search, "Hold mode should create the search field only when search starts.")
                        }
                    }
                    let ready = presentationMatches && framesMatch(panel.frame, expectedFrame) && panel.animationBehavior == .none
                    let state = ready ? "ready" : "\(panel.frame) vs \(expectedFrame), visible windows \(visible.count)"
                    do { try write("opened", contents: state) } catch { XCTFail("Could not record the open picker. \(error)") }
                }
                if observedSelection != picker.selectedIndex {
                    observedSelection = picker.selectedIndex
                    do { try write("selection", contents: String(picker.selectedIndex + 1)) } catch {
                        XCTFail("Could not record the selection. \(error)")
                    }
                }
                guard dismissal != .releasePoll, exists("dismiss") else { return false }
                if dismissal == .optionAlias {
                    switch aliasStep {
                    case .open, .reopen:
                        guard panel.isKeyWindow else { return false }
                        if aliasStep == .reopen { post(kVK_Tab, characters: "\t") }
                        post(kVK_ANSI_A, characters: "a", flags: .option)
                        aliasStep = aliasStep == .open ? .emptyReturn : .cancel
                    case .emptyReturn, .cancel:
                        guard editingAlias else { return false }
                        XCTAssertTrue(panel.isVisible && framesMatch(panel.frame, expectedFrame))
                        post(kVK_Option, characters: "", type: .flagsChanged)
                        releasedSearchModifier = true
                        if aliasStep == .emptyReturn {
                            post(kVK_Return, characters: "\r")
                            aliasStep = .reopen
                        } else {
                            post(kVK_Escape, characters: "\u{1B}")
                            aliasStep = .confirm
                        }
                    case .confirm:
                        guard panel.isKeyWindow else { return false }
                        XCTAssertEqual(panel.contentView?.subviews.filter { $0 is NSSearchField }.count, 1)
                        post(kVK_Return, characters: "\r")
                        return true
                    }
                    return false
                } else if dismissal.searches {
                    if let hold = dismissal.hold, !releasedSearchModifier {
                        if !sentSearchTrigger {
                            post(kVK_ANSI_S, characters: "s", flags: hold.modifier)
                            post(kVK_ANSI_S, characters: "s", type: .keyUp, flags: hold.modifier)
                            sentSearchTrigger = true
                        } else if let search = panel.contentView?.subviews.first(where: { $0 is NSSearchField }) as? NSSearchField,
                            search.isEditable
                        {
                            XCTAssertGreaterThanOrEqual(search.frame.minY, 12)
                            post(hold == .command ? kVK_Command : kVK_Option, characters: "", type: .flagsChanged)
                            releasedSearchModifier = true
                        }
                        return false
                    }
                    // Send the filter and Return as separate events to the panel's text field.
                    if !typedSearch {
                        if dismissal == .search {
                            guard let content = panel.contentView, let scroll = scrollView(in: content),
                                let document = scroll.documentView
                            else { return false }
                            let origin = scroll.contentView.bounds.origin
                            initialScrollY = origin.y
                            let offset: CGFloat = document.isFlipped ? 300 : -300
                            scroll.contentView.scroll(to: CGPoint(x: origin.x, y: origin.y + offset))
                            scroll.reflectScrolledClipView(scroll.contentView)
                            XCTAssertGreaterThan(abs(scroll.contentView.bounds.minY - origin.y), 100)
                        }
                        post(kVK_ANSI_7, characters: "7")
                        typedSearch = true
                        return false
                    }
                    guard picker.selectedIndex == 6 else { return false }
                    if let initialScrollY {
                        guard let content = panel.contentView, let scroll = scrollView(in: content),
                            abs(scroll.contentView.bounds.minY - initialScrollY) <= 36
                        else { return false }
                    }
                    post(kVK_Return, characters: "\r")
                } else if dismissal.hold != nil {
                    post(kVK_Command, characters: "", type: .flagsChanged, flags: [.option])
                } else {
                    post(kVK_Escape, characters: "\u{1B}")
                }
                return true
            }
            if sentDismissal { timer.invalidate() }
        }
        RunLoop.main.add(timer, forMode: .common)
        defer { timer.invalidate() }
        let faded = showPanel && fadeDuration > 0 && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        var handoffs: [CGWindowID] = []
        let result = try picker.pick(
            modifierFlags: {
                if releasedSearchModifier { return [] }
                return dismissal == .releasePoll && exists("dismiss") ? [.option] : [.command, .option]
            },
            showPanel: showPanel,
            onSelection: { (selection) throws(WinchError) in
                handoffs.append(selection.identity.id)
                do {
                    try #require(panel.isVisible == faded, "The handoff must begin while a fading panel is still visible.")
                    if dismissal == .releaseEventDuringHandoff && index < fixtureCount {
                        try write("handoff", contents: String(selection.identity.id))
                        try waitFor("The parent did not complete the simulated focus handoff.") { exists("finish-handoff") }
                    }
                } catch {
                    throw WinchError(String(describing: error))
                }
            }
        )
        try #require(handoffs == (result.map { [$0.identity.id] } ?? []))
        try #require(exists("dismiss") && !app.windows.contains(where: \.isVisible))
        try #require(panel.alphaValue == (faded ? 0 : 1))
        try write("dismissed", contents: String(result?.identity.id ?? 0))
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
