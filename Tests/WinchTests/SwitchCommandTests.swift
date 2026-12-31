import ApplicationServices
import CoreGraphics
import Darwin
import Foundation
import Synchronization
import Testing

@testable import Winch
@testable import WinchSwitcher

@Test(arguments: [true, false])
func previewPromptRestartsExpiredDiscoveryBudget(granted: Bool) {
    var budget = AccessibilityReadBudget(duration: .zero)
    #expect(budget.isExpired)
    let available = SwitchCommand.requestPreviewPermission(budget: &budget) { granted }
    #expect(available == granted)
    #expect(!budget.isExpired)
}

@Test func previewPermissionRetriesAfterRevocationOrLauncherRestart() throws {
    let command = try #require(SwitchCommand(arguments: []))
    var history = WindowHistory()
    func request(_ pid: pid_t, available: Bool = false) -> Bool {
        command.shouldRequestPreviewAccess(available: available, launcher: pid, history: &history)
    }
    #expect(request(10))
    #expect(!request(10))
    #expect(request(11))
    #expect(!request(11, available: true))
    #expect(request(11))
    for argument in ["-no-previews", "-style=icons", "-style=list"] {
        let other = try #require(SwitchCommand(arguments: [argument]))
        let prompted = other.shouldRequestPreviewAccess(available: false, launcher: 12, history: &history)
        #expect(!prompted)
        #expect(history.previewAccessRequestPID == 11)
    }
}

@Test func switchOptionsCanBeCombined() throws {
    let command = try #require(SwitchCommand(arguments: ["-app", "-display=current", "-hold=option", "-no-previews"]))
    #expect(command.byApplication && command.desktopScope == .screen && command.hold == .option && !command.showPreviews)
    #expect(SwitchCommand(arguments: ["-reverse", "-hold=cmd"])?.reverse == true)
    #expect(SwitchCommand(arguments: ["--hold=cmd"]) == nil)
    #expect(SwitchCommand(arguments: ["-hold=cmd", "-hold=option"]) == nil)
    #expect(SwitchCommand(arguments: ["-request-preview-access"])?.requestPreviewAccess == true)
    #expect(SwitchCommand(arguments: ["-request-preview-access", "-app"]) == nil)
    #expect(SwitchCommand(arguments: ["--request-preview-access"]) == nil)
    #expect(SwitchCommand(arguments: ["-display=all"])?.desktopScope == .current)
    #expect(SwitchCommand(arguments: ["-display=current", "-display=all"])?.desktopScope == .current)
    #expect(SwitchCommand(arguments: ["-desktop=all"])?.desktopScope == .all)
    #expect(SwitchCommand(arguments: ["-desktop=current"])?.desktopScope == .current)
    #expect(SwitchCommand(arguments: ["-desktop=screen"])?.desktopScope == .screen)
    #expect(SwitchCommand(arguments: ["-desktop=other"]) == nil)
}

@Test func switchDisplayStylesUseSingleDashOptions() {
    #expect(SwitchCommand(arguments: [])?.style == .thumbnails)
    #expect(SwitchCommand(arguments: ["-style=icons", "-hold=cmd"])?.style == .icons)
    #expect(SwitchCommand(arguments: ["-style=list", "-desktop=all"])?.style == .list)
    #expect(SwitchCommand(arguments: ["-style=unknown"]) == nil)
}

private func pickerWindows(_ count: Int) -> [SwitchCandidate] {
    (1...count).map { id in
        SwitchCandidate(identity: identity(UInt32(id)), title: "Window \(id)", applicationName: "Terminal", icon: nil, size: .zero)
    }
}

@MainActor
private func listPicker(_ candidates: [SwitchCandidate], byApplication: Bool = false) -> PickerModel {
    PickerModel(
        candidates: candidates, selected: 0, area: CGRect(x: 0, y: 0, width: 1200, height: 900),
        thumbnailWidth: nil, style: .list, byApplication: byApplication)
}

@Test(arguments: [("w", SwitchHeldKey.close), ("q", .quit), ("a", .alias), ("m", .minimize), ("h", .hide)])
func switcherOnlyActsOnDeliberateHeldPresses(_ key: String, action: SwitchHeldKey) {
    #expect(SwitchHeldKey.action(key, holding: true, mode: .held, repeating: false) == action)
    let afterEdit = SwitchHeldKey.action(key, holding: true, mode: .explicit, repeating: false)
    #expect(afterEdit == (action == .alias ? .alias : nil))
    #expect(SwitchHeldKey.action(key, holding: true, mode: .held, repeating: true) == .ignoreRepeat)
    #expect(SwitchHeldKey.action(key, holding: true, mode: .search, repeating: false) == nil)
    #expect(SwitchHeldKey.action(key, holding: false, mode: .held, repeating: false) == nil)
}

@MainActor
@Test func visibilityTogglesKeepSelectionAndCardOrder() throws {
    let windows = pickerWindows(3)
    let other = SwitchCandidate(identity: identity(4, pid: 200), title: "Mail", applicationName: "Mail", icon: nil, size: .zero)
    let model = listPicker(windows + [other])
    model.updateVisibility(try #require(model.request(for: .minimize)))
    #expect(model.candidates.map(\.minimized) == [true, false, false, false])
    #expect(model.selected == 0 && model.skipRelease)
    model.updateVisibility(try #require(model.request(for: .minimize)))
    #expect(!model.candidates[0].minimized && model.selected == 0 && !model.skipRelease)

    model.updateVisibility(try #require(model.request(for: .hide)))
    #expect(model.candidates.map(\.hidden) == [true, true, true, false])
    #expect(model.selected == 0 && model.skipRelease)
    model.updateVisibility(try #require(model.request(for: .hide)))
    #expect(model.candidates.allSatisfy { !$0.hidden })
    #expect(model.selected == 0 && !model.skipRelease)
    #expect(model.candidates.map(\.identity) == (windows + [other]).map(\.identity))
}

@MainActor
@Test func navigationBeforeAndAfterMinimizeConfirmation() throws {
    let model = listPicker(pickerWindows(3))
    let action = try #require(model.request(for: .minimize))
    model.advance(1)
    model.updateVisibility(action)
    #expect(model.candidates[0].minimized)
    #expect(!model.skipRelease && model.selected == 1)

    model.updateVisibility(try #require(model.request(for: .minimize)))
    #expect(model.skipRelease)
    model.advance(1)
    #expect(!model.skipRelease && model.selected == 2)
}

@MainActor
@Test func unhidingDoesNotRestoreTheLastMinimizedWindowOnRelease() throws {
    let model = listPicker(pickerWindows(1))
    for key in [SwitchHeldKey.minimize, .hide, .hide] {
        model.updateVisibility(try #require(model.request(for: key)))
    }
    #expect(model.skipRelease)
    model.updateVisibility(try #require(model.request(for: .minimize)))
    #expect(!model.skipRelease && model.selected == 0)
}

@MainActor
@Test(arguments: [SwitchHeldKey.minimize, .hide])
func releaseAfterClosingToggledWindow(_ key: SwitchHeldKey) throws {
    var windows = pickerWindows(2)
    windows[1].minimized = true
    let model = listPicker(windows, byApplication: true)
    model.updateVisibility(try #require(model.request(for: key)))
    #expect(model.skipRelease)
    #expect(model.remove(.close(windows[0].identity)))
    #expect(model.candidates[0].hidden == (key == .hide))
    #expect(model.skipRelease == (key == .hide))
}

@MainActor
@Test(arguments: [SwitchHeldKey.minimize, .hide])
func timedOutToggleSuppressesReleaseUntilSelectionChanges(_ key: SwitchHeldKey) throws {
    let model = listPicker(pickerWindows(2))
    model.updateVisibility(try #require(model.request(for: key)), confirmed: false)
    model.advance(2)
    #expect(model.skipRelease && !model.candidates[0].hiddenOrMinimized)
    model.advance(1)
    #expect(!model.skipRelease)
}

@Test func confirmingCloseDoesNotRequireSiblingWindowIDs() {
    // Application elements give us distinct AX handles without requiring window access.
    let target = AccessibleWindow(AXUIElementCreateApplication(getpid()))
    let sibling = AccessibleWindow(AXUIElementCreateApplication(getppid()))
    #expect(!SwitchAction.confirmsClose(of: target, in: Desktop.accessibleWindowList(.attributeUnsupported, value: nil)))
    #expect(SwitchAction.confirmsClose(of: target, in: Desktop.accessibleWindowList(.noValue, value: nil)))
    #expect(!SwitchAction.confirmsClose(of: target, in: [sibling, target]))
    #expect(SwitchAction.confirmsClose(of: target, in: [sibling]))
}

@MainActor
@Test func closingWindowsAdvancesThenFallsBackAndDismisses() {
    let windows = pickerWindows(3)
    let model = listPicker(windows)
    model.advance(1)
    #expect(model.remove(.close(windows[1].identity)))
    #expect(model.candidates.map(\.identity) == [windows[0].identity, windows[2].identity])
    #expect(model.selected == 1)
    #expect(model.fullLayout.frame == listPicker([windows[0], windows[2]]).fullLayout.frame)
    #expect(model.remove(.close(windows[2].identity)))
    #expect(model.selected == 0)
    #expect(!model.remove(.close(windows[0].identity)))
}

@MainActor
@Test func searchTracksRecoveredAndRemovedWindows() {
    let windows = pickerWindows(3)
    let model = listPicker([windows[0]])
    model.query = "Window 3"
    #expect(model.displayedIndices.isEmpty)
    #expect(model.appendRecovered(windows))
    #expect(model.displayedIndices == [2])
    #expect(model.remove(.close(windows[0].identity)))
    #expect(model.displayedIndices == [1])
}

@MainActor
@Test func appPickerPromotesRankedSiblingsUntilQuit() {
    let windows = pickerWindows(3)
    let other = SwitchCandidate(identity: identity(4, pid: 200), title: "Mail", applicationName: "Mail", icon: nil, size: .zero)
    let model = listPicker([windows[0], other, windows[1]], byApplication: true)
    #expect(model.candidates.map(\.identity) == [windows[0].identity, other.identity])
    #expect(!model.appendRecovered(windows))
    model.updateAliases(["docs": windows[1].identity])
    model.query = "docs"
    #expect(model.displayedIndices.isEmpty)
    for index in 0..<2 {
        #expect(model.remove(.close(windows[index].identity)))
        #expect(model.candidates[model.selected].identity == windows[index + 1].identity)
        #expect(model.visibleSelection == (index == 0 ? windows[1].identity : nil))
    }
    #expect(model.remove(.quit(windows[2].identity.pid)))
    #expect(!model.appendRecovered(windows))
    #expect(model.candidates.map(\.identity) == [other.identity])
}

@MainActor
@Test func quittingRemovesOnlyTheTargetProcessAndPreservesNavigation() {
    let windows = [10, 20, 10, 10, 30].enumerated().map { index, pid in
        SwitchCandidate(
            identity: identity(UInt32(index + 1), pid: pid_t(pid)), title: "Window \(index)", applicationName: "Editor", icon: nil,
            size: .zero)
    }
    let model = listPicker(windows)
    model.advance(2)
    #expect(model.remove(.quit(10)))
    #expect(model.candidates.map(\.identity) == [windows[1].identity, windows[4].identity])
    #expect(model.selected == 1)
    model.query = "Window 4"
    #expect(model.displayedIndices == [1])
    #expect(model.remove(.quit(20)))
    #expect(model.selected == 0 && model.displayedIndices == [0])
    #expect(!model.remove(.quit(30)))
}

@MainActor
@Test func switchSearchPreservesWindowOrderAndSelection() {
    let candidates = [
        SwitchCandidate(identity: identity(1), title: "Budget 2027", applicationName: "Numbers", icon: nil, size: .zero),
        SwitchCandidate(identity: identity(2), title: "Launch checklist", applicationName: "Safari", icon: nil, size: .zero),
        SwitchCandidate(identity: identity(3), title: "Launch budget", applicationName: "Safari", icon: nil, size: .zero),
    ]
    let model = listPicker(candidates)
    model.query = "SAFARI launch"
    #expect(model.displayedIndices == [1, 2])
    #expect(model.selected == 1)
    #expect(model.layout.rows == [0..<1, 1..<2])
    model.moveRow(1)
    #expect(model.selected == 2)
    #expect(model.index(after: 1) == 1)
    model.query = "missing"
    #expect(model.displayedIndices.isEmpty && model.selectedPosition == nil)
    model.query = ""
    #expect(model.displayedIndices == [0, 1, 2] && model.selected == 2)
}

@MainActor
@Test func switchSearchPrefersExactAndPrefixMatchesOverNewerSubstrings() {
    let titles = ["Prelaunch checklist", "Launcher", "Marketing launch", "Láunch", "Design launch"]
    let candidates = titles.enumerated().map { index, title in
        SwitchCandidate(identity: identity(UInt32(index + 1)), title: title, applicationName: "Notes", icon: nil, size: .zero)
    }
    let model = listPicker(candidates)
    model.query = "LAUNCH"
    #expect(model.displayedIndices == [3, 2, 4, 1, 0])
    #expect(model.selected == 3 && model.selectedPosition == 0)
    #expect(model.index(after: 1) == 2)
    model.query = "notes design"
    #expect(model.displayedIndices == [4] && model.selected == 4)
    model.query = ""
    #expect(model.displayedIndices == [0, 1, 2, 3, 4])
}

@MainActor
@Test func switchSearchRanksContiguousPhrasesBeforeScatteredWords() {
    let titles = ["Budget for launch", "Prelaunch budget", "Launch budget 2027", "Launch budget", "Launch: budget draft"]
    let candidates = titles.enumerated().map { index, title in
        SwitchCandidate(identity: identity(UInt32(index + 1)), title: title, applicationName: "Notes", icon: nil, size: .zero)
    }
    let model = listPicker(candidates)
    model.query = "LAUNCH budget"
    #expect(model.displayedIndices == [3, 2, 4, 0, 1])
    #expect(model.selected == 3 && model.selectedPosition == 0)
}

@Test func switchOrderUsesRecencyAcrossIncludedSpacesAndKeepsRestorableWindowsLast() {
    let current = identity(1, pid: 10)
    let currentPeer = identity(2, pid: 20)
    let remotePeer = identity(3, pid: 20)
    let remote = identity(4, pid: 30)
    let minimizedHere = identity(5, pid: 30)
    let minimizedElsewhere = identity(6, pid: 40)
    let hidden = identity(7, pid: 50)
    let available = [current, minimizedHere, remote, remotePeer, hidden, currentPeer, minimizedElsewhere]
    let recent = [minimizedElsewhere, minimizedHere, remotePeer, remote, currentPeer]
    let hiddenOrMinimized: Set<WindowIdentity> = [minimizedHere, minimizedElsewhere, hidden]
    #expect(
        orderedSwitchWindows(
            available, focused: current, recent: recent,
            hiddenOrMinimized: hiddenOrMinimized
        ) == [current, remotePeer, remote, currentPeer, minimizedElsewhere, minimizedHere, hidden])
    #expect(
        orderedSwitchWindows(
            [current, minimizedHere, hidden, currentPeer], focused: current, recent: recent,
            hiddenOrMinimized: hiddenOrMinimized
        ) == [current, currentPeer, minimizedHere, hidden])
}

@Test func switcherKeepsVisibleWindowsWhenAnAppStopsRespondingDuringMinimization() throws {
    let requests = [
        SwitchAppRequest(pid: 10, visible: [1, 2], inactive: [3], hidden: false),
        SwitchAppRequest(pid: 20, visible: [4], inactive: [], hidden: false),
        SwitchAppRequest(pid: 30, visible: [5], inactive: [], hidden: nil),
        SwitchAppRequest(pid: 40, visible: [6], inactive: [], hidden: true),
    ]
    let snapshots = readSwitchAppSnapshots(
        requests, budgetExpired: { false },
        windowsForApp: { pid -> [DiscoveryWindowFixture]? in pid == 20 ? [] : nil }
    )
    let stalled = try #require(snapshots[10])
    #expect(stalled.listed == [1: false, 2: false])
    #expect(stalled.restorable.isEmpty)
    #expect(stalled.needsRetry)
    for pid: pid_t in [20, 30, 40] {
        #expect(snapshots[pid]?.listed.isEmpty == true)
        #expect(snapshots[pid]?.needsRetry == false)
    }
}

@Test(arguments: [true, false])
func switcherKeepsSiblingWindowsAfterAnIncompleteIDRead(_ timeout: Bool) throws {
    let expired = Mutex(false)
    let request = SwitchAppRequest(pid: 10, visible: [1, 2], inactive: [], hidden: false)
    let snapshots = readSwitchAppSnapshots(
        [request], budgetExpired: { expired.withLock { $0 } },
        windowsForApp: { _ in
            [
                DiscoveryWindowFixture(
                    isMinimized: false,
                    readID: {
                        expired.withLock { $0 = timeout }
                        return 1
                    }, readTitle: { "First" }),
                DiscoveryWindowFixture(isMinimized: false, readID: { nil }, readTitle: { nil }),
            ]
        })
    let snapshot = try #require(snapshots[10])
    #expect(snapshot.listed == [1: false, 2: false])
    #expect(snapshot.titles[1] == (timeout ? nil : "First"))
}

@Test(arguments: [true, false])
func switcherRecoversMinimizedWindowsAfterAnIncompleteRead(_ hasSibling: Bool) {
    let request = SwitchAppRequest(pid: 10, visible: hasSibling ? [1] : [], inactive: [3], hidden: false)
    let initial = readSwitchAppSnapshots(
        [request], budgetExpired: { false },
        windowsForApp: { _ -> [DiscoveryWindowFixture]? in
            hasSibling ? [DiscoveryWindowFixture(isMinimized: nil, readID: { 2 }, readTitle: { nil })] : nil
        })
    #expect(initial[10]?.listed == (hasSibling ? [1: false] : [:]))
    let retry = switchRetryRequests([request], snapshots: initial)
    let recovered = readSwitchAppSnapshots(
        retry, budgetExpired: { false },
        windowsForApp: { _ in
            [1, 2, 3].map { id in
                DiscoveryWindowFixture(isMinimized: id != 1, readID: { CGWindowID(id) }, readTitle: { nil })
            }
        })
    // Include the minimized window on the inactive desktop, but skip the visible sibling.
    #expect(recovered[10]?.restorable.map(\.id) == [2, 3])
}

@MainActor
@Test(arguments: [SwitchStyle.thumbnails, .icons, .list])
func recoveredWindowsReflowLikeOpeningWithAllWindows(_ style: SwitchStyle) {
    let area = CGRect(x: 100, y: 50, width: 1440, height: 900)
    let windows = pickerWindows(4)
    let model = PickerModel(candidates: [windows[0]], selected: 0, area: area, thumbnailWidth: 240, style: style)
    #expect(model.appendRecovered(windows))
    let expected = SwitchPanelLayout(area: area, windows: windows.map(\.size), thumbnailWidth: 240, style: style)
    #expect(model.layout.frame == expected.frame)
    #expect(model.layout.rows == expected.rows)
    #expect(model.selected == 0)
}

@MainActor
@Test func recoveredWindowsPreserveSelectionAndSearch() {
    let candidates = pickerWindows(3)
    let model = listPicker(Array(candidates.prefix(2)))
    model.query = "Terminal"
    model.moveRow(1)
    #expect(model.appendRecovered(candidates))
    #expect(model.selected == 1)
    #expect(model.displayedIndices == [0, 1, 2])
    var minimized = candidates[1]
    minimized.minimized = true
    #expect(!model.appendRecovered([minimized]))
    #expect(model.request(for: .minimize) == .minimize(minimized.identity, false))
    model.query = "Window 3"
    #expect(model.displayedIndices == [2])
    model.query = ""
    #expect(model.layout.cards.count == 3)
}

@Test func slowTitleReadLeavesAllIdentifiedWindowsInTheSwitcher() throws {
    struct ReadState {
        var identified: Set<CGWindowID> = []
        var identifiedWhenSlowTitleStarted: Set<CGWindowID> = []
        var requestedTitles: Set<CGWindowID> = []
        var expired = false
    }

    let state = Mutex(ReadState())
    let makeWindow: @Sendable (CGWindowID, Bool) -> DiscoveryWindowFixture = { id, minimized in
        DiscoveryWindowFixture(
            isMinimized: minimized,
            readID: {
                state.withLock { _ = $0.identified.insert(id) }
                return id
            },
            readTitle: {
                state.withLock {
                    $0.requestedTitles.insert(id)
                    if id == 1 {
                        $0.identifiedWhenSlowTitleStarted = $0.identified
                        // Simulate a title lookup that times out and consumes the remaining budget.
                        $0.expired = true
                        return nil
                    }
                    return "Window \(id)"
                }
            }
        )
    }
    let requests = [
        SwitchAppRequest(pid: 10, visible: [1, 2], inactive: [3], hidden: false),
        SwitchAppRequest(pid: 20, visible: [5], inactive: [], hidden: false),
    ]
    let snapshots = readSwitchAppSnapshots(
        requests, budgetExpired: { state.withLock { $0.expired } },
        windowsForApp: { pid in
            pid == 10 ? [makeWindow(1, false), makeWindow(2, false), makeWindow(3, true), makeWindow(4, true)] : [makeWindow(5, false)]
        }
    )
    let first = try #require(snapshots[10])
    let second = try #require(snapshots[20])
    #expect(state.withLock { $0.identifiedWhenSlowTitleStarted } == [1, 2, 3, 4, 5])
    #expect(first.listed == [1: false, 2: false, 3: true, 4: true])
    #expect(first.restorable.map(\.id) == [4])
    #expect(second.listed == [5: false])
    #expect(first.titles.isEmpty)
    #expect(state.withLock { $0.requestedTitles }.isDisjoint(with: [2, 3, 4]))
}

private struct DiscoveryWindowFixture: SwitchDiscoveryWindow {
    let isMinimized: Bool?
    let readID: @Sendable () -> CGWindowID?
    let readTitle: @Sendable () -> String?

    var id: CGWindowID? { readID() }
    var frame: CGRect? { CGRect(x: 0, y: 0, width: 200, height: 200) }
    var title: String? { readTitle() }
}

@Test func switcherAnnouncesOnlyKnownInactiveDesktopNumbers() {
    var candidate = SwitchCandidate(identity: identity(1), title: "Budget", applicationName: "Numbers", icon: nil, size: .zero)
    #expect(candidate.accessibilityLabel == "Budget, Numbers")
    candidate.otherDesktop = true
    #expect(candidate.accessibilityLabel == "Budget, Numbers")
    candidate.inactiveDesktopNumber = 12
    #expect(candidate.accessibilityLabel == "Budget, Numbers, Desktop 12")
}

@Test func inactiveDesktopsExcludeTheActiveSpaceFromEveryDisplay() {
    let displays: [[String: Any]] = [
        ["Current Space": ["id64": UInt64(3)], "Spaces": [["id64": UInt64(3)], ["id64": UInt64(5)]]],
        ["Current Space": ["id64": UInt64(8)], "Spaces": [["id64": UInt64(7)], ["id64": UInt64(8)]]],
    ]
    #expect(Spaces.inactiveDesktops(from: displays) == [5, 7])
    #expect(Spaces.desktopNumbers(from: displays) == [3: 1, 5: 2, 7: 1, 8: 2])
}

@Test func desktopRouteUsesTheDestinationDisplaysOwnDesktopOrder() {
    let displays: [[String: Any]] = [
        ["Display Identifier": "Main", "Current Space": ["id64": UInt64(3)], "Spaces": [["id64": UInt64(3)], ["id64": UInt64(5)]]],
        ["Display Identifier": "second", "Current Space": ["id64": UInt64(8)], "Spaces": [["id64": UInt64(7)], ["id64": UInt64(8)]]],
    ]
    #expect(Spaces.destination(for: [7], in: displays) == .init(id: 7, display: "second", steps: -1))
    #expect(Spaces.destination(for: [5], in: displays) == .init(id: 5, display: "Main", steps: 1))
    #expect(Spaces.destination(for: [5, 8], in: displays) == .init(id: 8, display: "second", steps: 0))
    #expect(Spaces.destination(for: [55], in: displays) == nil)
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

@Test func offscreenWindowDiscoveryRequiresAWindowIDAndUsableBounds() {
    let frame = CGRect(x: -200, y: 30, width: 720, height: 480)
    func hiddenWindow(_ id: CGWindowID, _ frame: CGRect?) -> Window? {
        offscreenSwitchWindow(
            pid: 100, id: id, frame: frame, scope: .current, belongsToInactiveSpace: false, includesFrame: { _ in true }
        )?.window
    }
    let hidden = hiddenWindow(8, frame)
    #expect(hidden?.pid == 100 && hidden?.id == 8 && hidden?.frame == frame)
    #expect(hiddenWindow(kCGNullWindowID, frame) == nil)
    #expect(hiddenWindow(8, nil) == nil)
    #expect(hiddenWindow(8, .zero) == nil)
}

@Test func hiddenWindowOnAnInactiveSpaceOnlyAppearsInAllDesktopsMode() {
    let frame = CGRect(x: 100, y: 30, width: 720, height: 480)
    func candidate(_ scope: SwitchDesktopScope, inactive: Bool, withinCurrentScreen: Bool = true) -> Bool? {
        offscreenSwitchWindow(
            pid: 100, id: 8, frame: frame, scope: scope, belongsToInactiveSpace: inactive, includesFrame: { _ in withinCurrentScreen }
        )?.otherDesktop
    }
    // The window's coordinates overlap the current screen in both Spaces.
    #expect(candidate(.current, inactive: true) == nil)
    #expect(candidate(.screen, inactive: true) == nil)
    #expect(candidate(.all, inactive: true) == true)
    #expect(candidate(.current, inactive: false) == false)
    #expect(candidate(.screen, inactive: false) == false)
    #expect(candidate(.screen, inactive: false, withinCurrentScreen: false) == nil)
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

@Test func switchPanelFadeAcceptsAnOptionalDuration() {
    #expect(SwitchCommand(arguments: [])?.fadeMilliseconds == 0)
    #expect(SwitchCommand(arguments: ["-fade", "-hold=cmd"])?.fadeMilliseconds == 250)
    #expect(SwitchCommand(arguments: ["-fade", "180", "-no-previews"])?.fadeMilliseconds == 180)
    #expect(SwitchCommand(arguments: ["-fade=500"])?.fadeMilliseconds == 500)
    #expect(SwitchCommand(arguments: ["-fade=0"])?.fadeMilliseconds == 0)
    #expect(SwitchCommand(arguments: ["-fade", "-1"]) == nil)
    #expect(SwitchCommand(arguments: ["-fade=501"]) == nil)
    #expect(SwitchCommand(arguments: ["-fade="]) == nil)
    #expect(SwitchCommand(arguments: ["-fade", "slow"]) == nil)
}

@Test func switchGridPacksNativeWindowShapesIntoCenteredRows() throws {
    let display = CGRect(x: -900, y: 30, width: 800, height: 900)
    let landscape = CGSize(width: 1600, height: 900)
    let portrait = CGSize(width: 900, height: 1600)
    let ultrawide = CGSize(width: 2400, height: 1000)
    let windows = [landscape, portrait, ultrawide, landscape]
    let grid = SwitchPanelLayout(area: display, windows: windows, thumbnailWidth: 280)
    #expect(grid.rows == [0..<2, 2..<4])
    #expect(!grid.requiresScrolling)
    #expect(grid.frame.midX == display.midX && grid.frame.midY == display.midY)
    for (card, window) in zip(grid.cards, windows) {
        let preview = try #require(card.preview)
        #expect(abs(preview.width / preview.height - window.width / window.height) < 0.001)
        #expect(preview.width <= 280)
    }
    #expect(grid.cards[1].width < grid.cards[0].width)
    #expect(grid.cards[2].height < grid.cards[0].height)
    #expect(grid.adjacentCard(from: 3, rowOffset: -1) == 1)
    #expect(grid.adjacentCard(from: 0, rowOffset: 1) == 2)
    #expect(grid.adjacentCard(from: 3, rowOffset: 1) == nil)
    #expect(grid.initialVisibleRows(around: 3) == grid.rows.indices)

    let largeWindows = Array(repeating: landscape, count: 12)
    let narrowDisplay = CGRect(x: 0, y: 0, width: 540, height: 500)
    let narrowGrid = SwitchPanelLayout(area: narrowDisplay, windows: largeWindows, thumbnailWidth: 640)
    #expect(narrowGrid.requiresScrolling)
    #expect(narrowGrid.rows.allSatisfy { $0.count == 1 })
    let narrowPreview = try #require(narrowGrid.cards[0].preview)
    #expect(abs(narrowPreview.width - 456) < 0.001)
    #expect(abs(narrowGrid.frame.width - 504) < 0.001 && narrowGrid.frame.height == 464)
}

@Test func switchGridBalancesRowsOnAnUltrawideDisplay() throws {
    let display = CGRect(x: 0, y: 30, width: 3440, height: 1410)
    let widths: [CGFloat] = [1400, 700, 1100, 1450, 840, 1380, 940, 940, 1000, 940, 945, 1170, 1170]
    let windows = widths.map { CGSize(width: $0, height: 900) }
    let grid = SwitchPanelLayout(area: display, windows: windows, thumbnailWidth: 280)
    try #require(grid.rows.count == 2)
    let rowWidths = grid.rows.map { row in
        grid.cards[row].reduce(CGFloat(0)) { $0 + $1.width } + CGFloat(row.count - 1) * grid.spacing
    }
    #expect(grid.rows.flatMap { $0 } == Array(windows.indices))
    #expect(abs(rowWidths[0] - rowWidths[1]) < 220)
    #expect(grid.frame.width <= 1800)
    #expect(grid.frame.midX == display.midX && grid.frame.midY == display.midY)
    #expect(!grid.requiresScrolling)
}

@Test func switchGridRebalancesMixedHeightRowsToAvoidScrolling() {
    let display = CGRect(x: 0, y: 0, width: 1280, height: 720)
    let wide = CGSize(width: 5120, height: 900)
    let tall = CGSize(width: 1600, height: 900)
    let windows = [wide, wide, wide, wide, wide, tall, wide, tall, wide, tall]
    let grid = SwitchPanelLayout(area: display, windows: windows, thumbnailWidth: 280)
    #expect(grid.rows.count == 4)
    #expect(grid.rows.flatMap { $0 } == Array(windows.indices))
    #expect(!grid.requiresScrolling)
    #expect(abs(grid.frame.height - 683.4375) < 0.001)
}

@Test(arguments: [
    CGSize(width: 600, height: 60),
    CGSize(width: 1280, height: 720),
    CGSize(width: 1920, height: 1080),
    CGSize(width: 900, height: 1400),
])
func switchGridFitsTheUsableDisplayAndScrollsToTheSelection(_ size: CGSize) {
    let display = CGRect(origin: CGPoint(x: -size.width, y: 30), size: size)
    let windows = Array(repeating: CGSize(width: 1600, height: 900), count: 40)
    let grid = SwitchPanelLayout(area: display, windows: windows, thumbnailWidth: 280)
    #expect(display.contains(grid.frame))
    #expect(grid.rows.flatMap { $0 } == Array(windows.indices))
    #expect(grid.frame.width <= size.width - 2 * grid.padding)
    #expect(grid.frame.height <= size.height - 2 * grid.padding)
    #expect(grid.requiresScrolling)
    let openingPreviews = grid.rows[grid.initialVisibleRows(around: 39)].flatMap { $0 }
    #expect(openingPreviews.contains(39))
    #expect(!openingPreviews.contains(0))
}

@Test func switchOrderUsesCurrentWindowThenObservedRecencyAndFrontToBackOrder() {
    let first = identity(1, pid: 10)
    let front = identity(2, pid: 20)
    let peer = identity(3, pid: 10)
    let recent = identity(4, pid: 30)
    let stale = WindowIdentity(pid: recent.pid, id: recent.id, launchedAt: .distantPast)
    let windows = [front, peer, first, recent]

    #expect(
        orderedSwitchWindows(windows, focused: first, recent: [stale, recent, first])
            == [first, recent, front, peer])
    #expect(orderedSwitchWindows(windows, focused: nil, recent: [stale]) == windows)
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
    var reads = 0
    func readPointer() -> CGPoint {
        reads += 1
        return pointer
    }
    #expect(switchDisplayIndex(focusedFrame: spanning, pointer: readPointer(), displays: displays) == 1)
    #expect(reads == 0)
    #expect(switchDisplayIndex(focusedFrame: offScreen, pointer: readPointer(), displays: displays) == 0)
    #expect(reads == 1)
    #expect(switchDisplayIndex(focusedFrame: nil, pointer: pointer, displays: displays) == 0)
}

@MainActor
@Test(arguments: [false, true])
func releasingBeforePresentationCommitsQueuedCyclesOnce(reverse: Bool) throws {
    let path = "/tmp/winch-switch-\(UUID().uuidString)"
    let hold: SwitchHold = reverse ? .option : .command
    let socket = try SwitchCycleSocket(path: path, hold: hold)
    defer { socket.finish() }
    let picker = SwitchPanel(
        candidates: pickerWindows(3), initialOffset: reverse ? -1 : 1, area: CGRect(x: 0, y: 0, width: 1200, height: 900),
        hold: hold, showPreviews: false, cycles: socket)
    #expect(picker.selectedIndex == (reverse ? 2 : 1))
    for direction in [reverse, !reverse, reverse] {
        try #require(SwitchCycleSocket.send(hold, reverse: direction, to: path))
    }
    try #require(SwitchCycleSocket.send(reverse ? .command : .option, reverse: true, to: path))
    var handoffs: [CGWindowID] = []
    let selection = try picker.pick(
        modifierFlags: { [] }, showPanel: false, onSelection: { handoffs.append($0.identity.id) })
    let expected: CGWindowID = reverse ? 2 : 3
    #expect(selection?.identity.id == expected)
    #expect(handoffs == [expected])
}

@MainActor
@Test(arguments: [false, true])
func delayedRecoveryDoesNotReintroduceClosedWindows(_ quit: Bool) {
    let windows = pickerWindows(2)
    let (a, sibling) = (windows[0], windows[1])
    let b = SwitchCandidate(identity: identity(3, pid: 200), title: "Mail", applicationName: "Mail", icon: nil, size: .zero)
    let model = listPicker([a, b])
    #expect(model.remove(quit ? .quit(a.identity.pid) : .close(a.identity)))
    let added = model.appendRecovered([a, b, sibling])
    #expect(added == !quit)
    #expect(model.candidates.map(\.identity) == (quit ? [b.identity] : [b.identity, sibling.identity]))
}

@Test func scrollingIncludesPartialRowsAndPrefetchesOneRowOnEachSide() {
    let grid = SwitchPanelLayout(
        area: CGRect(x: 0, y: 0, width: 1200, height: 720),
        windows: Array(repeating: CGSize(width: 1600, height: 900), count: 40), thumbnailWidth: 280)
    let stride = grid.cards[0].height + grid.spacing
    let top = grid.padding + 2 * stride + 1
    let visible = grid.visibleRows(in: top..<(top + 2 * stride))
    #expect(visible == 2..<5)
    #expect(grid.adjacentPreviewIndices(to: visible) == Array(grid.rows[1]) + Array(grid.rows[5]))
    #expect(grid.adjacentPreviewIndices(to: 0..<2) == Array(grid.rows[2]))
    let end = grid.rows.count
    #expect(grid.adjacentPreviewIndices(to: (end - 2)..<end) == Array(grid.rows[end - 3]))
    #expect(grid.adjacentPreviewIndices(to: 0..<0).isEmpty)
}

@MainActor
@Test func scrolledPreviewsSurviveReflowAndFollowSearch() {
    let windows = (1...21).map { id in
        SwitchCandidate(
            identity: identity(UInt32(id)), title: "Window \(id)", applicationName: id.isMultiple(of: 2) ? "Mail" : "Notes", icon: nil,
            size: .zero)
    }
    let model = PickerModel(
        candidates: Array(windows.prefix(20)), selected: 0, area: CGRect(x: 0, y: 0, width: 360, height: 500), thumbnailWidth: 280)
    let layout = model.layout
    var visible: [CGWindowID] = []
    var nearby: [CGWindowID] = []
    model.viewportChanged = {
        visible = $0.map(\.id)
        nearby = $1.map(\.id)
    }
    let top = layout.padding + 2 * (layout.cards[0].height + layout.spacing)
    model.updateViewport(top..<(top + 2 * layout.cards[0].height + layout.spacing))
    #expect(visible == [3, 4] && nearby == [2, 5])
    #expect(model.selected == 0)
    #expect(model.remove(.close(windows[19].identity)))
    #expect(model.previewViewport.visible.map(\.id) == [3, 4])
    #expect(model.appendRecovered([windows[20]]))
    #expect(model.previewViewport.visible.map(\.id) == [3, 4])
    #expect(model.previewViewport.prefetch.map(\.id) == [2, 5])
    model.query = "Mail"
    #expect(visible == [6, 8] && nearby == [4, 10])
    model.query = "missing"
    #expect(visible.isEmpty && nearby.isEmpty)
}

@MainActor
@Test(arguments: [SwitchStyle.thumbnails, .icons, .list])
func scrollingAwayDisablesActionsWithoutChangingSelection(_ style: SwitchStyle) {
    let windows = pickerWindows(30)
    let model = PickerModel(
        candidates: windows, selected: 0, area: CGRect(x: 0, y: 0, width: 360, height: 500),
        thumbnailWidth: 280, style: style, mode: .held)
    #expect(model.layout.requiresScrolling)
    model.updateViewport(0..<400)
    #expect(model.visibleSelection == windows[0].identity)
    model.updateViewport(500..<900)
    #expect(model.visibleSelection == nil)
    #expect(model.request(for: .minimize) == nil && model.request(for: .hide) == nil)
    #expect(model.selected == 0)
    model.updateViewport(0..<400)
    #expect(model.visibleSelection == windows[0].identity)
}

@Test func aVisibleRowCanContainAFullyClippedCard() {
    let sizes = [CGSize(width: 1600, height: 200), CGSize(width: 1600, height: 900)]
    let layout = SwitchPanelLayout(area: CGRect(x: 0, y: 0, width: 1200, height: 600), windows: sizes, thumbnailWidth: 280)
    let top = layout.padding + layout.cards[0].height
    #expect(!layout.isVisible(0, in: top..<(top + 20)))
    #expect(layout.isVisible(1, in: top..<(top + 20)))
}

@MainActor
@Test func closingNinthCardScrollsToItsReplacementAfterReflow() {
    let windows = pickerWindows(11)
    let model = PickerModel(
        candidates: windows, selected: 8, area: CGRect(x: 0, y: 0, width: 1200, height: 720), thumbnailWidth: 280,
        mode: .held)
    model.updateViewport(0..<(model.layout.frame.height - model.layout.footerHeight))
    let before = model.scrollSelection
    #expect(model.visibleSelection == windows[8].identity)
    #expect(model.remove(.close(windows[8].identity)))
    #expect(model.selected == 8 && model.visibleSelection == nil)
    #expect(model.scrollSelection != before)
    #expect(model.scrollSelection?.rowStart == 8)
}

@MainActor
@Test func aliasSearchRecoversAfterLockContention() async {
    let model = listPicker(pickerWindows(2))
    var reads = 0
    await model.loadAliases { () throws(WinchError) in
        reads += 1
        if reads == 1 {
            model.query = "docs"
            throw .windowLockBusy
        }
        return ["docs": identity(2)]
    }
    #expect(reads == 2 && model.displayedIndices == [1] && model.selected == 1)
}

@MainActor
@Test func aliasSearchTracksWindowIdentityAndReassignment() {
    let windows = pickerWindows(2)
    let model = listPicker(windows)
    let stale = WindowIdentity(pid: 100, id: 2, launchedAt: .distantPast)
    model.updateAliases(["window": identity(2), "docs": identity(2), "old": stale])
    model.query = "WINDOW"
    #expect(model.displayedIndices == [1, 0])
    model.query = "terminal doc"
    #expect(model.displayedIndices == [1])
    model.updateAliases(["docs": identity(1), "old": stale])
    #expect(model.displayedIndices == [0] && model.selected == 0)
    model.query = "old"
    #expect(model.displayedIndices.isEmpty)
}

@MainActor
@Test func aliasEditingDefersRecoveryUntilThePickerResumes() {
    let windows = pickerWindows(2)
    let model = listPicker([windows[0]])
    model.mode = .alias
    #expect(!model.appendRecovered([windows[1]]) && model.candidates.count == 1)
    #expect(model.finishAlias() && model.candidates.count == 2)
    #expect(model.visibleSelection == identity(1) && model.mode == .explicit)
}

@Test func aliasEditorAvoidsScrolledSelection() {
    let area = CGRect(x: -1200, y: 120, width: 1200, height: 600)
    let layout = SwitchPanelLayout(area: area, windows: Array(repeating: .zero, count: 20), thumbnailWidth: nil, style: .list)
    let offset = 5 * (layout.cards[0].height + layout.spacing)
    for row in [5, 12] {
        let editor = layout.aliasEditorFrame(size: CGSize(width: 360, height: 124), selected: row, scrollOffset: offset)
        let top = layout.frame.maxY + offset - editor.maxY
        #expect(area.contains(editor) && !layout.isVisible(row, in: top..<(top + editor.height)))
    }
}
