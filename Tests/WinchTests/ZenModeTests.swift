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

@Test func zenRestoresOnlyRecordedChangesAndSkipsMissingTargets() throws {
    let region = "/winch-zen-\(UUID().uuidString.prefix(16))"
    defer { _ = shm_unlink(region) }
    let storage = try SharedWindowHistory(name: region)
    let launch = Date(timeIntervalSince1970: 12345)
    let hidden = ZenChange.hideApplication(pid: 200, launchedAt: launch)
    let minimized = ZenChange.minimizeWindow(WindowIdentity(pid: 100, id: 2, launchedAt: launch))
    let alreadyHidden = ZenChange.hideApplication(pid: 300, launchedAt: launch)
    let alreadyMinimized = ZenChange.minimizeWindow(WindowIdentity(pid: 100, id: 3, launchedAt: launch))
    var history = try storage.load()

    try history.enterZen(
        [hidden, alreadyHidden, minimized, alreadyMinimized],
        apply: { change in
            #expect((try? storage.load().zenChanges?.last) == change)
            return change == hidden || change == minimized ? .changed : .unavailable
        },
        checkpoint: { saved throws(WinchError) in
            do { try storage.save(saved) } catch { throw WinchError(error.localizedDescription) }
        }
    )

    let reopened = try SharedWindowHistory(name: region)
    var resumed = try reopened.load()
    #expect(resumed.zenChanges == [hidden, minimized])
    var restoreAttempts: [ZenChange] = []
    try resumed.leaveZen(
        restore: { change in
            restoreAttempts.append(change)
            return change == minimized ? .unavailable : .changed
        },
        checkpoint: { saved throws(WinchError) in
            do { try reopened.save(saved) } catch { throw WinchError(error.localizedDescription) }
        }
    )

    #expect(restoreAttempts == [minimized, hidden])
    #expect(try storage.load().zenChanges == nil)
}

@Test func zenRetainsOnlyFailedRestorationsForRetry() throws {
    let launch = Date(timeIntervalSince1970: 12345)
    let refused = ZenChange.hideApplication(pid: 200, launchedAt: launch)
    let unavailable = ZenChange.hideApplication(pid: 300, launchedAt: launch)
    var history = WindowHistory()
    history.zenChanges = [unavailable, refused]

    var attempts: [ZenChange] = []
    #expect(throws: WinchError.self) {
        try history.leaveZen(
            restore: { change in
                attempts.append(change)
                return change == refused ? .failed : .unavailable
            }, checkpoint: { _ in })
    }
    #expect(attempts == [refused, unavailable])
    #expect(history.zenChanges == [refused])

    try history.leaveZen(restore: { _ in .changed }, checkpoint: { _ in })
    #expect(history.zenChanges == nil)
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
