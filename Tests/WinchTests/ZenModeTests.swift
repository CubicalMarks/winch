import CoreGraphics
import Darwin
import Foundation
import Testing

@testable import Winch
@testable import WinchCLI

@Test func snapshotUsesTheWindowRadiusWhenAvailable() {
    #expect(snapshotCornerRadius([26, 26, 26, 26]) == 26)
    #expect(snapshotCornerRadius([0, 0, 0, 0]) == 0)
    #expect(snapshotCornerRadius(nil) == 16)
    #expect(snapshotCornerRadius([12, 12, 0, 0]) == 16)
    #expect(snapshotCornerRadius([12]) == 16)
    #expect(snapshotCornerRadius([.infinity, .infinity, .infinity, .infinity]) == 16)
}

@Test func parsesZenAsAStandaloneToggle() {
    #expect(WindowCommand(arguments: ["zen"]) == .zen)
    #expect(WindowCommand(arguments: ["zen", "on"]) == nil)
}

@Test(arguments: [-1, 1])
func zenWithoutFocusPrefersTheFrontmostWindowOnThePointerDisplay(_ side: Int) {
    let main = CGRect(x: 0, y: 0, width: 1200, height: 900)
    let other = main.offsetBy(dx: CGFloat(side) * main.width, dy: 0)
    let windows = [
        Window(pid: 100, frame: main, id: 1),
        Window(pid: 200, frame: other, id: 2),
        Window(pid: 300, frame: other, id: 3),
    ]
    let pointer = CGPoint(x: other.midX, y: other.midY)
    let selected = zenFocus(onScreen: windows, focused: nil, pointer: pointer, displays: [main, other]) { candidate in
        WindowIdentity(pid: candidate.pid, id: candidate.id, launchedAt: .distantPast)
    }
    #expect(selected?.id == 2)
}

@Test func zenFallsBackToAnotherDisplayWhenLocalWindowsCannotTakeFocus() {
    let main = CGRect(x: 0, y: 0, width: 1200, height: 900)
    let other = main.offsetBy(dx: main.width, dy: 0)
    let windows = [
        Window(pid: 100, frame: other, id: 1),
        Window(pid: 200, frame: CGRect(x: 0, y: 0, width: 20, height: 20), id: 2),
        Window(pid: 300, frame: main, id: 3),
    ]
    var attempts: [CGWindowID] = []
    let selected = zenFocus(onScreen: windows, focused: nil, pointer: .zero, displays: [main, other]) { candidate in
        attempts.append(candidate.id)
        guard candidate.id == 1 else { return nil }
        return WindowIdentity(pid: candidate.pid, id: candidate.id, launchedAt: .distantPast)
    }
    #expect(attempts == [3, 1])
    #expect(selected?.id == 1)
}

@Test func zenKeepsVisibleFocusAndRequiresAConfirmedReplacementForStaleFocus() {
    let frame = CGRect(x: 0, y: 0, width: 1200, height: 900)
    let front = Window(pid: 100, frame: frame, id: 1)
    let back = Window(pid: 200, frame: frame, id: 2)
    let current = WindowIdentity(pid: back.pid, id: back.id, launchedAt: .distantPast)
    var attempts: [CGWindowID] = []
    func select(_ windows: [Window]) -> WindowIdentity? {
        zenFocus(onScreen: windows, focused: current, pointer: .zero, displays: [frame]) { candidate in
            attempts.append(candidate.id)
            return nil
        }
    }
    #expect(select([front, back]) == current)
    #expect(select([]) == nil)
    #expect(attempts.isEmpty)
    #expect(select([front]) == nil)
    #expect(attempts == [front.id])
}

@Test(arguments: [true, false])
func zenTargetsOnlyTheFocusedSpaceWhenDisplaysHaveSeparateSpaces(_ separateSpaces: Bool) throws {
    let displays = [CGRect(x: -1200, y: 0, width: 1200, height: 900), CGRect(x: 0, y: 0, width: 1600, height: 900)]
    let focused = WindowIdentity(pid: 100, id: 1, launchedAt: Date(timeIntervalSince1970: 12345))
    let windows = [
        Window(pid: 100, frame: displays[0], id: 1),
        Window(pid: 100, frame: displays[0], id: 2),
        Window(pid: 100, frame: displays[1], id: 3),
        Window(pid: 200, frame: displays[0], id: 4),
        Window(pid: 200, frame: displays[0], id: 5),
        Window(pid: 300, frame: displays[1], id: 6),
    ]

    let targets = try #require(zenTargets(onScreen: windows, focused: focused, separateSpaces: separateSpaces, displays: displays))
    #expect(targets.applications == (separateSpaces ? [200] : [300, 200]))
    #expect(targets.siblingWindows == (separateSpaces ? [2] : [2, 3]))
    #expect(targets.frontToBack.map(\.id) == (separateSpaces ? [1, 2, 4, 5] : [1, 2, 3, 4, 5, 6]))
    #expect(zenTargets(onScreen: Array(windows.dropFirst()), focused: focused, separateSpaces: separateSpaces, displays: displays) == nil)
}

@Test(arguments: [true, false])
func zenUnhidesApplicationsByTheirBackmostWindow(_ interleaved: Bool) throws {
    let launch = Date(timeIntervalSince1970: 12345)
    let front = WindowIdentity(pid: 100, id: 1, launchedAt: launch)
    let green = WindowIdentity(pid: 200, id: 2, launchedAt: launch)
    let red = WindowIdentity(pid: 300, id: 3, launchedAt: launch)
    let yellow = WindowIdentity(pid: 200, id: 4, launchedAt: launch)
    let order = ZenWindowOrder(frontToBack: interleaved ? [front, green, red, yellow] : [front, green, yellow, red])
    let first = ZenChange.hideApplication(pid: green.pid, launchedAt: launch)
    let second = ZenChange.hideApplication(pid: red.pid, launchedAt: launch)
    var record = ZenRestoreRecord(entries: [.init(change: second), .init(change: first)], windowOrder: order)
    var restored: [ZenChange] = []
    try record.leave(
        restore: { entry in
            restored.append(entry.change)
            return .changed
        }, checkpoint: { _ in })
    #expect(restored == (interleaved ? [first, second] : [second, first]))
}

@Test func zenOrderRaisesOnlyTheWindowsNeededToRestoreTheRecordedStack() {
    let launch = Date(timeIntervalSince1970: 12345)
    let front = WindowIdentity(pid: 100, id: 1, launchedAt: launch)
    let middle = WindowIdentity(pid: 200, id: 2, launchedAt: launch)
    let back = WindowIdentity(pid: 100, id: 3, launchedAt: launch)
    let order = ZenWindowOrder(frontToBack: [front, middle, back])
    let restored = [middle, back, front]

    #expect(order.windowsToRaise(current: restored, keepingFocusOn: front) == [front])
    #expect(order.windowsToRaise(current: [back, front, middle], keepingFocusOn: front) == [middle, front])
    #expect(order.windowsToRaise(current: order.frontToBack, keepingFocusOn: front).isEmpty)
}

@Test func zenOrderSkipsMissingAndRelaunchedWindowsAndKeepsCurrentFocusFirst() {
    let launch = Date(timeIntervalSince1970: 12345)
    let front = WindowIdentity(pid: 100, id: 1, launchedAt: launch)
    let missing = WindowIdentity(pid: 200, id: 2, launchedAt: launch)
    let focused = WindowIdentity(pid: 100, id: 3, launchedAt: launch)
    let replacement = WindowIdentity(pid: missing.pid, id: missing.id, launchedAt: launch.addingTimeInterval(60))
    let order = ZenWindowOrder(frontToBack: [front, missing, focused])

    #expect(order.windowsToRaise(current: [front, replacement, focused], keepingFocusOn: focused) == [focused])
    #expect(order.windowsToRaise(current: [focused, front], keepingFocusOn: focused).isEmpty)
    #expect(order.windowsToRaise(current: [replacement], keepingFocusOn: nil).isEmpty)
}

@Test func zenOrderRepairsLateStackChangesAcrossRepeatedToggles() {
    let launch = Date(timeIntervalSince1970: 12345)
    let front = WindowIdentity(pid: 100, id: 1, launchedAt: launch)
    let middle = WindowIdentity(pid: 200, id: 2, launchedAt: launch)
    let back = WindowIdentity(pid: 100, id: 3, launchedAt: launch)
    let desired = [front, middle, back]
    var beforeZen = desired

    for _ in 0..<3 {
        let order = ZenWindowOrder(frontToBack: beforeZen)
        var current = [middle, back, front]
        var raised: [WindowIdentity] = []
        var observations = 0

        order.restore(
            from: current, keepingFocusOn: front, withinBudget: { true },
            raise: { window in
                raised.append(window)
                current.removeAll { $0 == window }
                current.insert(window, at: 0)
            },
            observe: { _ in
                observations += 1
                // A window arrives at the wrong level after the first correction.
                if observations == 1 { current = [front, back, middle] }
                return current
            })

        #expect(raised == [front, middle, front])
        #expect(current == desired)
        beforeZen = current
    }
}

@Test func zenOrderStopsRetryingWhenAccessibilityMakesNoProgress() {
    let launch = Date(timeIntervalSince1970: 12345)
    let front = WindowIdentity(pid: 100, id: 1, launchedAt: launch)
    let back = WindowIdentity(pid: 200, id: 2, launchedAt: launch)
    let order = ZenWindowOrder(frontToBack: [front, back])
    let actual = [back, front]
    var raised: [WindowIdentity] = []

    order.restore(
        from: actual, keepingFocusOn: front, withinBudget: { true },
        raise: { raised.append($0) },
        observe: { prior in
            #expect(prior == actual)
            return actual
        })

    #expect(raised == [front])
}

@Test func zenRecordSurvivesOlderWindowHistoryWrites() throws {
    let zenName = "/winch-zen-\(UUID().uuidString.prefix(16))"
    let historyName = "/winch-test-\(UUID().uuidString.prefix(16))"
    defer {
        _ = shm_unlink(zenName)
        _ = shm_unlink(historyName)
    }
    let storage = try SharedSessionRecord(name: zenName)
    let legacy = try SharedSessionRecord(name: historyName)
    let launch = Date(timeIntervalSince1970: 12345)
    let hidden = ZenChange.hideApplication(pid: 200, launchedAt: launch)
    let minimized = ZenChange.minimizeWindow(WindowIdentity(pid: 100, id: 2, launchedAt: launch))
    let alreadyHidden = ZenChange.hideApplication(pid: 300, launchedAt: launch)

    // The prototype wrote its Zen record into the same payload as normal window history.
    struct LegacyZenPayload: Encodable {
        let frameChanges: [String] = []
        let zenChanges: [ZenChange]
    }
    try legacy.save(LegacyZenPayload(zenChanges: [hidden]))
    var record = try ZenRestoreRecord.load(from: storage) { legacy }
    let order = ZenWindowOrder(frontToBack: [WindowIdentity(pid: 100, id: 2, launchedAt: launch)])
    try record.enter(
        [minimized, alreadyHidden], windowOrder: order,
        apply: { change in
            let saved = try? storage.load(ZenRestoreRecord.self)
            #expect(saved?.entries.last?.change == change)
            #expect(saved?.entries.last?.pendingThrough != nil)
            #expect(saved?.windowOrder == order)
            return change == minimized ? .changed : .unavailable
        },
        checkpoint: { saved throws(WinchError) in
            do { try storage.save(saved) } catch { throw WinchError(error.localizedDescription) }
        })

    // Like a pre-Zen picker, decode and rewrite only the known history fields.
    let pickerHistory = try SharedWindowHistory(name: historyName)
    var history = pickerHistory.load()
    history.previewAccessRequestPID = getpid()
    try pickerHistory.save(history)

    let reopened = try SharedSessionRecord(name: zenName)
    var resumed = try ZenRestoreRecord.load(from: reopened) { legacy }
    #expect(resumed.entries.map(\.change) == [hidden, minimized])
    #expect(resumed.windowOrder == order)
    #expect(resumed.entries.allSatisfy { $0.pendingThrough == nil })
    var restoreAttempts: [ZenChange] = []
    try resumed.leave(
        restore: { entry in
            restoreAttempts.append(entry.change)
            return entry.change == minimized ? .unavailable : .changed
        },
        checkpoint: { saved throws(WinchError) in
            do { try reopened.save(saved) } catch { throw WinchError(error.localizedDescription) }
        })
    #expect(restoreAttempts == [minimized, hidden])

    // An empty dedicated record must never import the prototype's payload again.
    try legacy.save(LegacyZenPayload(zenChanges: [hidden]))
    let cleared = try ZenRestoreRecord.load(from: storage) { legacy }
    #expect(cleared.entries.isEmpty)
    #expect(cleared.windowOrder == nil)
}

@Test func zenRetainsOnlyFailedRestorationsForRetry() throws {
    let launch = Date(timeIntervalSince1970: 12345)
    let refused = ZenChange.hideApplication(pid: 200, launchedAt: launch)
    let unavailable = ZenChange.hideApplication(pid: 300, launchedAt: launch)
    var record = ZenRestoreRecord(entries: [.init(change: unavailable), .init(change: refused)])

    var attempts: [ZenChange] = []
    #expect(throws: WinchError.self) {
        try record.leave(
            restore: { entry in
                attempts.append(entry.change)
                return entry.change == refused ? .failed : .unavailable
            }, checkpoint: { _ in })
    }
    #expect(attempts == [refused, unavailable])
    #expect(record.entries.map(\.change) == [refused])

    try record.leave(restore: { _ in .changed }, checkpoint: { _ in })
    #expect(record.entries.isEmpty)
}

@Test func zenRestoresAnAppThatHidesAfterTheInitialConfirmationFails() throws {
    let change = ZenChange.hideApplication(pid: 200, launchedAt: Date(timeIntervalSince1970: 12345))
    var record = ZenRestoreRecord()
    #expect(throws: WinchError.self) {
        try record.enter([change], apply: { _ in .failed }, checkpoint: { _ in })
    }
    let entry = try #require(record.entries.first)
    #expect(entry.change == change)
    #expect(entry.pendingThrough != nil)

    var readsBeforeUnhide = 0
    var unhideRequested = false
    try record.leave(
        restore: { pending in
            setZenApplicationHidden(
                false, pendingHideThrough: pending.pendingThrough,
                isHidden: {
                    if unhideRequested { return false }
                    readsBeforeUnhide += 1
                    return readsBeforeUnhide >= 3
                }, isTerminated: { false },
                request: {
                    unhideRequested = true
                    return false
                })
        }, checkpoint: { _ in })

    #expect(unhideRequested)
    #expect(record.entries.isEmpty)
}

@Test func zenKeepsAnUnconfirmedHideAfterItsWaitExpires() throws {
    let hiddenLater = ZenChange.hideApplication(pid: 200, launchedAt: Date(timeIntervalSince1970: 12345))
    let unrelated = ZenChange.hideApplication(pid: 300, launchedAt: Date(timeIntervalSince1970: 12345))
    let expired = Date(timeIntervalSince1970: 12345)
    var record = ZenRestoreRecord(entries: [.init(change: unrelated), .init(change: hiddenLater, pendingThrough: expired)])
    var hidden = false
    var terminated = false
    var unhideRequests = 0

    func restore(_ entry: ZenRestoreRecord.Entry) -> ZenChangeResult {
        if entry.change == unrelated { return .changed }
        return setZenApplicationHidden(
            false, pendingHideThrough: entry.pendingThrough,
            isHidden: { hidden }, isTerminated: { terminated },
            request: {
                unhideRequests += 1
                hidden = false
                return true
            })
    }

    #expect(throws: WinchError.self) {
        try record.leave(restore: restore, checkpoint: { _ in })
    }
    #expect(record.entries.map(\.change) == [hiddenLater])
    #expect(unhideRequests == 0)

    hidden = true
    try record.leave(restore: restore, checkpoint: { _ in })
    #expect(record.entries.isEmpty)
    #expect(unhideRequests == 1)

    terminated = true
    var afterExit = ZenRestoreRecord(entries: [.init(change: hiddenLater, pendingThrough: expired)])
    try afterExit.leave(restore: restore, checkpoint: { _ in })
    #expect(afterExit.entries.isEmpty)
    #expect(unhideRequests == 1)
}

@Test func zenKeepsAWindowWhenAccessibilityCannotReadItsListOrMinimizedState() {
    let id: CGWindowID = 5
    let unreadable: ZenWindowSnapshot<Bool>? = nil
    let empty = ZenWindowSnapshot<Bool>([], id: { _ in id })
    let readable = ZenWindowSnapshot([true], id: { _ in id })
    #expect(restoreZenWindow(id, in: unreadable, isMinimized: { $0 }, restore: { _ in }) == .failed)
    #expect(restoreZenWindow(id, in: empty, isMinimized: { $0 }, restore: { _ in }) == .unavailable)
    #expect(restoreZenWindow(id, in: readable, isMinimized: { _ in nil }, restore: { _ in }) == .failed)

    var requested = false
    var readsAfterRequest = 0
    let result = restoreZenWindow(
        id, in: readable,
        isMinimized: { _ in
            if !requested { return true }
            readsAfterRequest += 1
            return readsAfterRequest == 1 ? nil : false
        }, restore: { _ in requested = true })
    #expect(result == .changed)
    #expect(readsAfterRequest >= 2)
}

@Test func zenChecksOffscreenWindowsOncePerIncompleteRestore() {
    let minimized: CGWindowID = 5
    let closed: CGWindowID = 6
    var reads = 0
    let exists = zenWindowLookup { options, relativeTo in
        reads += 1
        #expect(options == .optionAll)
        #expect(relativeTo == kCGNullWindowID)
        return [[kCGWindowNumber as String: minimized, kCGWindowIsOnscreen as String: false]]
    }
    let snapshot = ZenWindowSnapshot<CGWindowID?>([nil], id: { $0 })
    func restore(_ id: CGWindowID) -> ZenChangeResult {
        restoreZenWindow(
            id, in: snapshot, windowExists: exists, isMinimized: { _ in nil },
            restore: { _ in Issue.record("Unexpected restore") })
    }
    #expect(reads == 0)
    #expect(restore(minimized) == .failed)
    #expect(restore(closed) == .unavailable)
    #expect(reads == 1)
}

@Test func zenTreatsFailedOrIncompleteWindowListsAsUnknown() {
    var reads = 0
    let failed = zenWindowLookup { _, _ in
        reads += 1
        return nil
    }
    #expect(failed(5) == nil)
    #expect(failed(6) == nil)
    #expect(reads == 1)
    let incomplete = zenWindowLookup { _, _ in [[:]] }
    #expect(incomplete(5) == nil)
}

@Test func zenDiscardsOnlyConfirmedClosedWindowsWhenAccessibilityIncludesAnUnreadableElement() throws {
    let launch = Date(timeIntervalSince1970: 12345)
    let closed = WindowIdentity(pid: 100, id: 4, launchedAt: launch)
    let unknown = WindowIdentity(pid: 100, id: 5, launchedAt: launch)
    var record = ZenRestoreRecord(entries: [.init(change: .minimizeWindow(closed)), .init(change: .minimizeWindow(unknown))])
    let snapshot = ZenWindowSnapshot<CGWindowID?>([nil], id: { $0 })
    var saved = record
    var queried: [CGWindowID] = []

    #expect(throws: WinchError.self) {
        try record.leave(
            restore: { entry in
                guard case .minimizeWindow(let window) = entry.change else { return .unavailable }
                return restoreZenWindow(
                    window.id, in: snapshot,
                    windowExists: { id in
                        queried.append(id)
                        return id == closed.id ? false : nil
                    },
                    isMinimized: { _ in nil }, restore: { _ in Issue.record("Unexpected restore") })
            }, checkpoint: { saved = $0 })
    }
    #expect(queried.sorted() == [closed.id, unknown.id])
    #expect(saved.entries.map(\.change) == [.minimizeWindow(unknown)])
    #expect(record == saved)
}

@Test func zenRestoresReadableWindowsAndRetriesMissingIDsFromAnIncompleteSnapshot() throws {
    let launch = Date(timeIntervalSince1970: 12345)
    let first = WindowIdentity(pid: 100, id: 4, launchedAt: launch)
    let second = WindowIdentity(pid: 100, id: 5, launchedAt: launch)
    var record = ZenRestoreRecord(entries: [.init(change: .minimizeWindow(first)), .init(change: .minimizeWindow(second))])
    var snapshot = ZenWindowSnapshot([first.id, nil], id: { $0 })
    var restored: [CGWindowID] = []

    func restore(_ entry: ZenRestoreRecord.Entry) -> ZenChangeResult {
        guard case .minimizeWindow(let window) = entry.change else { return .unavailable }
        return restoreZenWindow(
            window.id, in: snapshot,
            windowExists: { id in
                #expect(id == second.id)
                return true
            }, isMinimized: { _ in !restored.contains(window.id) },
            restore: { _ in restored.append(window.id) })
    }

    #expect(throws: WinchError.self) {
        try record.leave(restore: restore, checkpoint: { _ in })
    }
    #expect(record.entries.map(\.change) == [.minimizeWindow(second)])
    #expect(restored == [first.id])

    snapshot = ZenWindowSnapshot([first.id, second.id], id: { $0 })
    try record.leave(restore: restore, checkpoint: { _ in })
    #expect(record.entries.isEmpty)
    #expect(restored == [first.id, second.id])
}

@Test func zenReportsFailedFocusHandoffAfterRestoringVisibility() throws {
    var visibilityRestored = false
    let error = try #require(throws: WinchError.self) {
        try completeZenRestore(
            {
                visibilityRestored = true
            },
            preserveFocus: {
                #expect(visibilityRestored)
                return false
            })
    }
    #expect(error.message.contains("could not return focus"))
    try completeZenRestore({}, preserveFocus: { nil })
}

@Test(arguments: [true, false])
func zenUsesObservedAppVisibilityEvenWhenTheRequestReportsFailure(_ hidden: Bool) {
    var currentVisibility = !hidden
    var requestSent = false
    var readsAfterRequest = 0

    let result = setZenApplicationHidden(
        hidden,
        isHidden: {
            if requestSent {
                readsAfterRequest += 1
                if readsAfterRequest == 2 { currentVisibility = hidden }
            }
            return currentVisibility
        }, isTerminated: { false },
        request: {
            requestSent = true
            return false
        })

    #expect(result == .changed)
    #expect(currentVisibility == hidden)
    #expect(readsAfterRequest >= 2)
}
