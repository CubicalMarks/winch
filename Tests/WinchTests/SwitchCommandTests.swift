import CoreGraphics
import Foundation
import Testing

@testable import Winch

@Test func switchOptionsCanBeCombined() throws {
    let command = try #require(SwitchCommand(arguments: ["--app", "--display=current", "--hold-option", "--no-previews"]))
    #expect(command.byApplication && command.currentDisplay && command.holdOption && !command.showPreviews)
    #expect(SwitchCommand(arguments: ["--request-preview-access"])?.requestPreviewAccess == true)
    #expect(SwitchCommand(arguments: ["--request-preview-access", "--app"]) == nil)
    #expect(SwitchCommand(arguments: ["--display=other"]) == nil)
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
