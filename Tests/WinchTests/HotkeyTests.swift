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
    #expect(
        config.bindings[Hotkey(keyCode: CGKeyCode(kVK_LeftArrow), modifiers: [.maskCommand, .maskShift])] == "winch focus left")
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

@Test func hotkeyConfigRejectsInvalidShellSyntaxWithBindingLocation() {
    #expect(throws: HotkeyError.self) {
        do {
            _ = try HotkeyConfiguration(file: configFile, source: "# comment\ncmd - tab : if")
        } catch {
            #expect(error.localizedDescription.hasPrefix("/sample/hotkeys.conf:2: "))
            throw error
        }
    }
}

@Test func hotkeyConfigSkipsAnUnreadableCandidateAndReportsErrorsInReadableFiles() throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let user = directory.appending(component: "user", directoryHint: .isDirectory)
    let system = directory.appending(component: "system", directoryHint: .isDirectory)
    let userConfig = user.appending(path: "winch/hotkeys.conf")
    let systemConfig = system.appending(path: "winch/hotkeys.conf")
    let environment = ["XDG_CONFIG_HOME": user.path, "XDG_CONFIG_DIRS": system.path]

    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: userConfig, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: systemConfig.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "alt - h : true".write(to: systemConfig, atomically: true, encoding: .utf8)

    let config = try HotkeyConfiguration.load(explicitPath: nil, environment: environment)
    #expect(config.file.path == systemConfig.path)

    try FileManager.default.removeItem(at: userConfig)
    try "alt - h : if".write(to: userConfig, atomically: true, encoding: .utf8)
    #expect(throws: HotkeyError.self) {
        do {
            _ = try HotkeyConfiguration.load(explicitPath: nil, environment: environment)
        } catch {
            #expect(error.localizedDescription.hasPrefix("\(userConfig.path):1: "))
            throw error
        }
    }
}

@Test func hotkeyRepeatsOnlyTheOriginalChordWhileHeld() throws {
    let config = try HotkeyConfiguration(
        file: configFile,
        source: "shift + alt - left : winch move left\nalt - left : other-command"
    )
    let code = CGKeyCode(kVK_LeftArrow)
    let move = Hotkey(keyCode: code, modifiers: [.maskAlternate, .maskShift])
    let other = Hotkey(keyCode: code, modifiers: .maskAlternate)

    var presses = HotkeyPresses(bindings: config.bindings)
    #expect(presses.keyDown(move, isRepeat: true) == .pass)
    #expect(presses.keyDown(move, isRepeat: false) == .run("winch move left"))
    #expect(presses.keyDown(move, isRepeat: true) == .run("winch move left"))
    #expect(presses.keyDown(other, isRepeat: true) == .consume)
    #expect(presses.keyUp(code) == .consume)
    #expect(presses.keyDown(move, isRepeat: true) == .pass)
}
