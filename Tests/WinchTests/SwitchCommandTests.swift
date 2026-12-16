import CoreGraphics
import Darwin
import Foundation
import Testing

@testable import Winch

@Test func switchOptionsCanBeCombined() throws {
    let command = try #require(SwitchCommand(arguments: ["-app", "-display=current", "-hold=option", "-no-previews"]))
    #expect(command.byApplication && command.desktopScope == .screen && command.hold == .option && !command.showPreviews)
    #expect(SwitchCommand(arguments: ["--hold=cmd"])?.hold == .command)
    #expect(SwitchCommand(arguments: ["--hold=cmd", "--hold=option"]) == nil)
    #expect(SwitchCommand(arguments: ["--request-preview-access"])?.requestPreviewAccess == true)
    #expect(SwitchCommand(arguments: ["--request-preview-access", "--app"]) == nil)
    #expect(SwitchCommand(arguments: ["--display=other"]) == nil)
    #expect(SwitchCommand(arguments: ["-display=all"])?.desktopScope == .current)
    #expect(SwitchCommand(arguments: ["-display=current", "-display=all"])?.desktopScope == .current)
    #expect(SwitchCommand(arguments: ["-desktop=all"])?.desktopScope == .all)
    #expect(SwitchCommand(arguments: ["-desktop=current"])?.desktopScope == .current)
    #expect(SwitchCommand(arguments: ["-desktop=screen"])?.desktopScope == .screen)
    #expect(SwitchCommand(arguments: ["-desktop=other"]) == nil)
}

@Test func activeSpacesComeFirstEvenWhenAnInactiveWindowWasUsedMoreRecently() {
    let current = identity(1, pid: 10)
    let currentPeer = identity(2, pid: 20)
    let remotePeer = identity(3, pid: 20)
    let remote = identity(4, pid: 30)
    let available = [current, remote, remotePeer, currentPeer]
    let recent = [remotePeer, remote, currentPeer]
    let otherDesktops: Set<WindowIdentity> = [remotePeer, remote]
    #expect(
        orderedSwitchWindows(available, focused: current, recent: recent, byApplication: false, otherDesktops: otherDesktops)
            == [current, currentPeer, remotePeer, remote])
    #expect(
        orderedSwitchWindows(available, focused: current, recent: recent, byApplication: true, otherDesktops: otherDesktops)
            == [current, currentPeer, remote])
}

@Test func inactiveDesktopsExcludeTheActiveSpaceFromEveryDisplay() {
    let displays: [[String: Any]] = [
        ["Current Space": ["id64": UInt64(3)], "Spaces": [["id64": UInt64(3)], ["id64": UInt64(5)]]],
        ["Current Space": ["id64": UInt64(8)], "Spaces": [["id64": UInt64(7)], ["id64": UInt64(8)]]],
    ]
    #expect(SwitchDesktops.inactiveDesktops(from: displays) == [5, 7])
}

@Test func desktopRouteUsesTheDestinationDisplaysOwnDesktopOrder() {
    let displays: [[String: Any]] = [
        ["Display Identifier": "Main", "Current Space": ["id64": UInt64(3)], "Spaces": [["id64": UInt64(3)], ["id64": UInt64(5)]]],
        ["Display Identifier": "second", "Current Space": ["id64": UInt64(8)], "Spaces": [["id64": UInt64(7)], ["id64": UInt64(8)]]],
    ]
    #expect(SwitchDesktops.destination(for: [7], in: displays) == .init(id: 7, display: "second", steps: -1))
    #expect(SwitchDesktops.destination(for: [5], in: displays) == .init(id: 5, display: "Main", steps: 1))
    #expect(SwitchDesktops.destination(for: [5, 8], in: displays) == .init(id: 8, display: "second", steps: 0))
    #expect(SwitchDesktops.destination(for: [55], in: displays) == nil)
}

@Test func processLaunchDateCanIdentifyAnAppWithoutAnAppKitLaunchDate() throws {
    let launch = try #require(processLaunchDate(for: getpid()))
    #expect(launch <= Date())
    #expect(processLaunchDate(for: getpid()) == launch)
    #expect(processLaunchDate(for: -1) == nil)
}

@Test func selectionRevalidatesTheKernelProcessWhenAppKitReportsADifferentLaunchTime() {
    let target = identity(1, pid: 10)
    let kernelLaunch = target.launchedAt.addingTimeInterval(-0.2)
    var candidate = SwitchCandidate(
        identity: target, title: "Test", applicationName: "Test", icon: nil, size: .zero, kernelLaunch: kernelLaunch
    )
    #expect(candidate.matchesProcess(kernelLaunch: kernelLaunch, appLaunch: nil))
    #expect(candidate.matchesProcess(kernelLaunch: kernelLaunch, appLaunch: target.launchedAt.addingTimeInterval(0.1)))
    #expect(!candidate.matchesProcess(kernelLaunch: kernelLaunch.addingTimeInterval(1), appLaunch: target.launchedAt))
    #expect(!candidate.matchesProcess(kernelLaunch: nil, appLaunch: target.launchedAt))

    candidate.kernelLaunch = nil
    #expect(candidate.matchesProcess(kernelLaunch: nil, appLaunch: target.launchedAt))
    #expect(!candidate.matchesProcess(kernelLaunch: nil, appLaunch: nil))
}

@Test func hiddenWindowDiscoveryRequiresARealNonMinimizedWindow() {
    let frame = CGRect(x: -200, y: 30, width: 720, height: 480)
    let hidden = hiddenSwitchWindow(pid: 100, id: 8, frame: frame, minimized: false)
    #expect(hidden?.pid == 100 && hidden?.id == 8 && hidden?.frame == frame)
    #expect(hiddenSwitchWindow(pid: 100, id: 8, frame: frame, minimized: true) == nil)
    #expect(hiddenSwitchWindow(pid: 100, id: nil, frame: frame, minimized: false) == nil)
    #expect(hiddenSwitchWindow(pid: 100, id: 8, frame: .zero, minimized: false) == nil)
}

@Test func unverifiedOtherDesktopWindowMustNotBeKnownClosedUnlessTheAppIsHidden() {
    #expect(!includesUnverifiedOtherDesktopWindow(appHidden: false, orderedIn: false))
    #expect(includesUnverifiedOtherDesktopWindow(appHidden: false, orderedIn: true))
    #expect(includesUnverifiedOtherDesktopWindow(appHidden: false, orderedIn: nil))
    #expect(includesUnverifiedOtherDesktopWindow(appHidden: true, orderedIn: false))
}

@Test func switchThumbnailSizeUsesScreenPoints() {
    #expect(SwitchCommand(arguments: [])?.thumbnailWidth == 280)
    #expect(SwitchCommand(arguments: ["-thumbnail-size", "360", "-hold=cmd"])?.thumbnailWidth == 360)
    #expect(SwitchCommand(arguments: ["-hold=cmd", "-thumbnail-size=128"])?.thumbnailWidth == 128)
    #expect(SwitchCommand(arguments: ["-thumbnail-size", "127"]) == nil)
    #expect(SwitchCommand(arguments: ["-thumbnail-size", "641"]) == nil)
    #expect(SwitchCommand(arguments: ["-thumbnail-size", "-app"]) == nil)
}

@Test func switchGridPacksNativeWindowShapesIntoCenteredRows() throws {
    let display = CGRect(x: -900, y: 30, width: 800, height: 900)
    let landscape = CGSize(width: 1600, height: 900)
    let portrait = CGSize(width: 900, height: 1600)
    let ultrawide = CGSize(width: 2400, height: 1000)
    let windows = [landscape, portrait, ultrawide, landscape]
    let grid = SwitchPanelLayout(area: display, windows: windows, thumbnailWidth: 280)
    #expect(grid.rows == [0..<3, 3..<4])
    #expect(grid.frame.midX == display.midX && grid.frame.midY == display.midY)
    for (card, window) in zip(grid.cards, windows) {
        let preview = try #require(card.preview)
        #expect(abs(preview.width / preview.height - window.width / window.height) < 0.001)
        #expect(preview.width <= 280)
    }
    #expect(grid.cards[1].width < grid.cards[0].width)
    #expect(grid.cards[2].height < grid.cards[0].height)
    #expect(grid.adjacentCard(from: 3, rowOffset: -1) == 1)
    #expect(grid.adjacentCard(from: 0, rowOffset: 1) == 3)
    #expect(grid.adjacentCard(from: 3, rowOffset: 1) == nil)

    let largeWindows = Array(repeating: landscape, count: 12)
    let narrowDisplay = CGRect(x: 0, y: 0, width: 540, height: 500)
    let narrowGrid = SwitchPanelLayout(area: narrowDisplay, windows: largeWindows, thumbnailWidth: 640)
    #expect(narrowGrid.rows.allSatisfy { $0.count == 1 })
    let narrowPreview = try #require(narrowGrid.cards[0].preview)
    #expect(abs(narrowPreview.width - 456) < 0.001)
    #expect(abs(narrowGrid.frame.width - 504) < 0.001 && narrowGrid.frame.height == 464)
}

@Test func switchOrderUsesCurrentWindowThenObservedRecencyAndFrontToBackOrder() {
    let first = identity(1, pid: 10)
    let front = identity(2, pid: 20)
    let peer = identity(3, pid: 10)
    let recent = identity(4, pid: 30)
    let stale = WindowIdentity(pid: recent.pid, id: recent.id, launchedAt: .distantPast)
    let windows = [front, peer, first, recent]

    #expect(
        orderedSwitchWindows(windows, focused: first, recent: [stale, recent, first], byApplication: false)
            == [first, recent, front, peer])
    #expect(
        orderedSwitchWindows(windows, focused: first, recent: [recent, peer], byApplication: true)
            == [first, recent, front])
    #expect(orderedSwitchWindows(windows, focused: nil, recent: [stale], byApplication: false) == windows)
}

@Test func focusRecencyDecodesOldHistoryAndKeepsBoundedUniqueWindows() throws {
    let data = Data(#"{"frameChanges":[]}"#.utf8)
    var history = try JSONDecoder().decode(WindowHistory.self, from: data)
    #expect(history.recentWindows.isEmpty)

    for index in 1...40 {
        history.recordFocus(from: identity(UInt32(index - 1)), to: identity(UInt32(index)))
    }
    history.recordFocus(from: identity(40), to: identity(20))
    #expect(history.previousFocus == identity(40))
    #expect(history.recentWindows.count == 32)
    #expect(history.recentWindows.prefix(3) == [identity(20), identity(40), identity(39)])
    #expect(Set(history.recentWindows).count == 32)

    let encoded = try JSONEncoder().encode(history)
    #expect(try JSONDecoder().decode(WindowHistory.self, from: encoded) == history)
}

private func identity(_ id: UInt32, pid: pid_t = 100) -> WindowIdentity {
    WindowIdentity(pid: pid, id: id, launchedAt: Date(timeIntervalSince1970: 12345))
}

@Test func switchDisplayPrefersTheFocusedWindowAndFallsBackToThePointer() {
    let displays = [
        CGRect(x: 0, y: 0, width: 1200, height: 900),
        CGRect(x: -1000, y: -700, width: 1000, height: 1000),
    ]
    let pointer = CGPoint(x: 200, y: 200)
    let spanning = CGRect(x: -340, y: 80, width: 400, height: 190)
    let offScreen = CGRect(x: 1400, y: 100, width: 200, height: 200)
    #expect(switchDisplayIndex(focusedFrame: spanning, pointer: pointer, displays: displays) == 1)
    #expect(switchDisplayIndex(focusedFrame: offScreen, pointer: pointer, displays: displays) == 0)
    #expect(switchDisplayIndex(focusedFrame: nil, pointer: pointer, displays: displays) == 0)
}
