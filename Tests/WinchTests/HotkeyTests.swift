import Carbon
import CoreGraphics
import Foundation
import Testing

@testable import WinchHotkey

private let configFile = URL(fileURLWithPath: "/sample/hotkeys.conf")

@Test func hotkeyConfigParsesCommonSKHDBindingsAndPreservesShellSyntax() throws {
    let source = """
          # These are config comments
        shift + cmd - left : winch focus left
        cmd - 0x30 : winch-switch -desktop=all -hold=cmd
        alt - h : printf '%s\\n' 'a:b # literal' > /tmp/example
        """
    let config = try HotkeyConfiguration(file: configFile, source: source)
    #expect(config.bindings[Hotkey(keyCode: CGKeyCode(kVK_LeftArrow), modifiers: [.maskCommand, .maskShift])] == "winch focus left")
    #expect(config.bindings[Hotkey(keyCode: CGKeyCode(kVK_Tab), modifiers: .maskCommand)] == "winch-switch -desktop=all -hold=cmd")
    #expect(
        config.bindings[Hotkey(keyCode: CGKeyCode(kVK_ANSI_H), modifiers: .maskAlternate)]
            == "printf '%s\\n' 'a:b # literal' > /tmp/example")
}

@Test func hotkeyConfigReportsDuplicateKeysWithEquivalentSpellings() {
    let source = "cmd + alt - tab : first\r\n\r\noption + command - 0x30 : second"
    #expect(throws: HotkeyError.self) {
        do {
            _ = try HotkeyConfiguration(file: configFile, source: source)
        } catch {
            #expect(error.localizedDescription == "/sample/hotkeys.conf:3: Duplicate key binding (first declared on line 1).")
            throw error
        }
    }
}

@Test func hotkeyConfigHonorsXDGOrderAndIgnoresRelativeEntries() {
    let files = HotkeyConfiguration.candidates(
        environment: ["XDG_CONFIG_HOME": "relative", "XDG_CONFIG_DIRS": "/first::relative:/second"],
        home: "/home/user"
    )
    #expect(
        files.map(\.path) == [
            "/home/user/.config/winch/hotkeys.conf",
            "/first/winch/hotkeys.conf",
            "/second/winch/hotkeys.conf",
        ])
    #expect(
        HotkeyConfiguration.candidates(
            environment: ["XDG_CONFIG_HOME": "/custom", "XDG_CONFIG_DIRS": ""],
            home: "/home/user"
        ).map(\.path) == ["/custom/winch/hotkeys.conf", "/etc/xdg/winch/hotkeys.conf"]
    )
}

@Test func hotkeyPressesConsumeRepeatsAndReleaseOnlyForMatchedPresses() {
    let bound = Hotkey(keyCode: CGKeyCode(kVK_Tab), modifiers: .maskAlternate)
    let extraModifier = Hotkey(keyCode: CGKeyCode(kVK_Tab), modifiers: [.maskAlternate, .maskShift])
    let capsLock = Hotkey(keyCode: CGKeyCode(kVK_Tab), modifiers: [.maskAlternate, .maskAlphaShift])
    var presses = HotkeyPresses(bindings: [bound: "switch"])

    #expect(presses.keyDown(extraModifier, isRepeat: false) == .pass)
    #expect(presses.keyDown(bound, isRepeat: true) == .pass)
    #expect(presses.keyUp(CGKeyCode(kVK_Tab)) == .pass)
    #expect(presses.keyDown(capsLock, isRepeat: false) == .run("switch"))
    #expect(presses.keyDown(extraModifier, isRepeat: true) == .consume)
    #expect(presses.keyUp(CGKeyCode(kVK_Tab)) == .consume)
    #expect(presses.keyDown(bound, isRepeat: false) == .run("switch"))
    #expect(presses.keyDown(extraModifier, isRepeat: false) == .pass)
    #expect(presses.keyUp(CGKeyCode(kVK_Tab)) == .pass)
}
