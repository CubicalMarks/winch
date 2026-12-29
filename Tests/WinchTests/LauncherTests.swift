import AppKit
import Testing

@testable import WinchLauncher

@MainActor
@Test func reopeningDuringUpdateOpensSetupInsteadOfRaisingTheUpdater() {
    var opened = false
    let delegate = UpdateDelegate { opened = true }
    let raiseUpdater = delegate.applicationShouldHandleReopen(.shared, hasVisibleWindows: true)
    #expect(opened && !raiseUpdater)
}
