import CoreGraphics
import Darwin
import Foundation
import Testing

@testable import Winch
@testable import WinchCLI

@Test func parsesZenAsAStandaloneToggle() {
    #expect(WindowCommand(arguments: ["zen"]) == .zen)
    #expect(WindowCommand(arguments: ["zen", "on"]) == nil)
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
    #expect(targets.applications == (separateSpaces ? [200] : [200, 300]))
    #expect(targets.siblingWindows == (separateSpaces ? [2] : [2, 3]))
    #expect(zenTargets(onScreen: Array(windows.dropFirst()), focused: focused, separateSpaces: separateSpaces, displays: displays) == nil)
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
    try record.enter(
        [minimized, alreadyHidden],
        apply: { change in
            let saved = try? storage.load(ZenRestoreRecord.self)
            #expect(saved?.entries.last?.change == change)
            #expect(saved?.entries.last?.pendingThrough != nil)
            return change == minimized ? .changed : .unavailable
        },
        checkpoint: { saved throws(WinchError) in
            do { try storage.save(saved) } catch { throw WinchError(error.localizedDescription) }
        })

    // Like a pre-Zen picker, decode and rewrite only the known history fields.
    let pickerHistory = try SharedWindowHistory(name: historyName)
    var history = try pickerHistory.load()
    history.requestedPreviewAccess = true
    try pickerHistory.save(history)

    let reopened = try SharedSessionRecord(name: zenName)
    var resumed = try ZenRestoreRecord.load(from: reopened) { legacy }
    #expect(resumed.entries.map(\.change) == [hidden, minimized])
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
    #expect(try ZenRestoreRecord.load(from: storage) { legacy }.entries.isEmpty)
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

@Test func zenKeepsAWindowWhenAccessibilityCannotReadItsListOrMinimizedState() {
    let id: CGWindowID = 5
    let unreadable: [CGWindowID: Bool]? = nil
    #expect(restoreZenWindow(id, in: unreadable, isMinimized: { $0 }, restore: { _ in }) == .failed)
    #expect(restoreZenWindow(id, in: [:], isMinimized: { (_: Bool) in true }, restore: { _ in }) == .unavailable)
    #expect(restoreZenWindow(id, in: [id: true], isMinimized: { _ in nil }, restore: { _ in }) == .failed)

    var requested = false
    var readsAfterRequest = 0
    let result = restoreZenWindow(
        id, in: [id: true],
        isMinimized: { _ in
            if !requested { return true }
            readsAfterRequest += 1
            return readsAfterRequest == 1 ? nil : false
        }, restore: { _ in requested = true })
    #expect(result == .changed)
    #expect(readsAfterRequest >= 2)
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
