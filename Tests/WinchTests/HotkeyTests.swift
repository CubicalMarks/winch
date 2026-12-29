import ApplicationServices
import Carbon
import CoreGraphics
import Foundation
import Testing
import WinchOutput

@testable import WinchHotkey

private let configFile = URL(fileURLWithPath: "/sample/hotkeys.conf")

@Test func agentAndItsWinchCommandsTimestampDiagnostics() throws {
    let agent = ["WINCH_READY_FILE": "/sample/ready", "PATH": "/bin"]
    let child = HotkeyListener.commandEnvironment(agent)
    #expect(child == ["WINCH_HOTKEY_LOG": "1", "PATH": "/bin"])
    for environment in [agent, child] {
        #expect(diagnostic("first\nsecond", environment: environment, isTerminal: true) == "first\nsecond")
        let lines = diagnostic("first\nsecond", environment: environment, isTerminal: false).split(separator: "\n")
        #expect(lines.map { $0.drop(while: { $0 != " " }) } == [" first", " second"])
        for line in lines {
            let stamp = String(line.prefix(while: { $0 != " " }))
            _ = try Date(stamp, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        }
    }
}

@Test func foregroundHotkeysLeaveCommandOutputAlone() {
    let environment = ["PATH": "/bin"]
    #expect(HotkeyListener.commandEnvironment(environment) == environment)
    #expect(diagnostic("first\nsecond", environment: environment, isTerminal: false) == "first\nsecond")
}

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
    let other = Hotkey(keyCode: bound.keyCode, modifiers: .maskControl)
    var presses = HotkeyPresses(bindings: [bound: "switch", other: "other"])

    #expect(presses.keyDown(extraModifier, isRepeat: false) == .pass)
    #expect(presses.keyDown(bound, isRepeat: true) == .pass)
    #expect(presses.keyUp(bound.keyCode) == .pass)
    #expect(presses.keyDown(capsLock, isRepeat: false) == .run("switch"))
    #expect(presses.keyDown(bound, isRepeat: true) == .run("switch"))
    #expect(presses.keyDown(other, isRepeat: true) == .consume)
    #expect(presses.keyDown(extraModifier, isRepeat: true) == .consume)
    #expect(presses.keyUp(bound.keyCode) == .consume)
    #expect(presses.keyDown(bound, isRepeat: true) == .pass)
    #expect(presses.keyDown(bound, isRepeat: false) == .run("switch"))
    #expect(presses.keyDown(extraModifier, isRepeat: false) == .pass)
    #expect(presses.keyUp(bound.keyCode) == .pass)
}

@Test func reloadKeepsHeldShortcutsCapturedUntilReleaseAndPauseClearsThem() {
    let key = Hotkey(keyCode: CGKeyCode(kVK_Tab), modifiers: .maskAlternate)
    var presses = HotkeyPresses(bindings: [key: "switch"])
    #expect(presses.keyDown(key, isRepeat: false) == .run("switch"))
    presses.bindings = [key: "switch"]
    #expect(presses.keyDown(key, isRepeat: true) == .run("switch"))
    presses.bindings = [key: "new"]
    #expect(presses.keyDown(key, isRepeat: true) == .consume)
    presses.bindings = [:]
    #expect(presses.keyDown(key, isRepeat: true) == .consume)
    #expect(presses.keyUp(key.keyCode) == .consume)
    presses.bindings = [key: "new"]
    #expect(presses.keyDown(key, isRepeat: false) == .run("new"))
    presses.paused = true
    presses.bindings = [key: "switch"]
    #expect(presses.keyDown(key, isRepeat: true) == .pass)
    #expect(presses.keyDown(key, isRepeat: false) == .pass)
    #expect(presses.keyUp(key.keyCode) == .pass)
    presses.paused = false
    #expect(presses.keyDown(key, isRepeat: true) == .pass)
    #expect(presses.keyDown(key, isRepeat: false) == .run("switch"))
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

@Test func watchedKeysRoundTripThroughTheBindingParser() throws {
    var presses = HotkeyPresses(bindings: [:])
    let flags: CGEventFlags = [.maskControl, .maskSecondaryFn, .maskNumericPad]
    let arrow = presses.eventKey(keyCode: CGKeyCode(kVK_LeftArrow), flags: flags)
    presses.flagsChanged(keyCode: CGKeyCode(kVK_Function), flags: .maskSecondaryFn)
    let fnArrow = presses.eventKey(keyCode: CGKeyCode(kVK_LeftArrow), flags: flags)
    let iso = Hotkey(keyCode: 0x0A, modifiers: .maskCommand)
    let tab = Hotkey(keyCode: CGKeyCode(kVK_Tab), modifiers: [])
    #expect(arrow.binding == "ctrl - left")
    #expect(fnArrow.binding == "fn + ctrl - left")
    #expect(iso.binding == "cmd - 0x0A")
    #expect(tab.binding == "tab")
    #expect(tab.hexCode == "0x30")
    for key in [arrow, fnArrow, iso, tab] {
        let config = try HotkeyConfiguration(file: configFile, source: "\(key.binding) : winch undo")
        #expect(config.bindings[key] == "winch undo")
    }
}

@Test @MainActor func watchTerminalCanWalkPastTheFirstProcess() {
    #expect(HotkeyWatch.isAncestor(getppid(), startingAt: getpid()))
    #expect(!HotkeyWatch.isAncestor(getpid(), startingAt: 1))
}

@Test func terminalWatchRequiresTheSameFocusedWindow() throws {
    var focused: AXUIElement?
    #expect(TerminalWindow(focusedWindow: { focused }) == nil)
    focused = AXUIElementCreateApplication(getpid())
    let window = try #require(TerminalWindow(focusedWindow: { focused }))
    focused = AXUIElementCreateApplication(getpid())
    #expect(window.isFocused)
    focused = AXUIElementCreateApplication(getppid())
    #expect(!window.isFocused)
    focused = nil
    #expect(!window.isFocused)
}

@Test func watchKeepsTheLastChordUntilTheNextModifierAndExitsOnPlainEscape() {
    let key = Hotkey(keyCode: CGKeyCode(kVK_Escape), modifiers: .maskAlternate)
    let plain = Hotkey(keyCode: key.keyCode, modifiers: [])
    var keys = WatchedKeys()
    #expect(keys.inspect(.flagsChanged, key: key) == .pass)
    #expect(keys.held == .maskAlternate)
    #expect(keys.inspect(.keyDown, key: key) == .show("0x35\talt - escape"))
    #expect(keys.pressed)
    #expect(keys.inspect(.keyDown, key: key, isRepeat: true) == .consume)
    #expect(keys.inspect(.keyUp, key: key) == .consume)
    #expect(keys.inspect(.flagsChanged, key: plain) == .pass)
    #expect(!keys.pressed && keys.key == key)
    #expect(keys.inspect(.flagsChanged, key: key) == .pass)
    #expect(keys.key == nil)
    #expect(keys.inspect(.leftMouseDown, key: key) == .pass)
    #expect(keys.inspect(.keyDown, key: plain) == .finish)
}

@Test func controlCIsInspectableInTheWindowAndQuitsOnlyInTheTerminal() {
    let key = Hotkey(keyCode: CGKeyCode(kVK_ANSI_C), modifiers: .maskControl)
    var window = WatchedKeys()
    var terminal = WatchedKeys(quitOnControlC: true)
    #expect(window.inspect(.keyDown, key: key) == .show("0x08\tctrl - c"))
    #expect(window.key?.binding == "ctrl - c")
    #expect(terminal.inspect(.keyDown, key: key) == .finish)
    let copy = Hotkey(keyCode: key.keyCode, modifiers: .maskCommand)
    #expect(terminal.inspect(.keyDown, key: copy) == .show("0x08\tcmd - c"))
}

@Test func fnResizeRequiresTheFunctionKeyAndPreservesOrdinaryArrows() throws {
    let source = """
        fn + ctrl - left : narrower
        fn + ctrl - right : wider
        fn + ctrl - up : shorter
        fn + ctrl - down : taller
        ctrl + alt - left : move
        """
    let config = try HotkeyConfiguration(file: configFile, source: source)
    var presses = HotkeyPresses(bindings: config.bindings)
    let fn = CGKeyCode(kVK_Function)
    let flags: CGEventFlags = [.maskControl, .maskSecondaryFn, .maskNumericPad]
    for (arrow, navigation, command) in [
        (kVK_LeftArrow, kVK_Home, "narrower"), (kVK_RightArrow, kVK_End, "wider"),
        (kVK_UpArrow, kVK_PageUp, "shorter"), (kVK_DownArrow, kVK_PageDown, "taller"),
    ] {
        for code in [CGKeyCode(arrow), CGKeyCode(navigation)] {
            let plain = presses.eventKey(keyCode: code, flags: flags)
            #expect(presses.keyDown(plain, isRepeat: false) == .pass)
            presses.flagsChanged(keyCode: fn, flags: .maskSecondaryFn)
            presses.flagsChanged(keyCode: CGKeyCode(kVK_Control), flags: flags)
            let resize = presses.eventKey(keyCode: code, flags: flags)
            #expect(presses.keyDown(resize, isRepeat: false) == .run(command))
            #expect(presses.keyDown(resize, isRepeat: true) == .run(command))
            presses.flagsChanged(keyCode: fn, flags: .maskControl)
            #expect(presses.keyDown(plain, isRepeat: true) == .consume)
            #expect(presses.keyUp(code) == .consume)
        }
    }
    let move = presses.eventKey(keyCode: CGKeyCode(kVK_LeftArrow), flags: flags.union(.maskAlternate))
    #expect(presses.keyDown(move, isRepeat: false) == .run("move"))
}

@Test func listenerStatusRequiresTheExactJobAndItsLivePID() {
    #expect(HotkeyAgent.listenerStatus(pid: 123, marker: "123 paused") == .paused)
    let label = HotkeyAgent.label
    let unrelated = "42\t0\t\(label)-other\n"
    #expect(HotkeyAgent.status(listing: unrelated, state: { _ in .active }) == .unloaded)
    #expect(HotkeyAgent.status(listing: "-\t1\t\(label)", state: { _ in .active }) == .stopped)
    let listing = unrelated + "123\t0\t\(label)\n"
    #expect(HotkeyAgent.status(listing: listing, state: { $0 == 42 ? .active : .starting }) == .starting)
    #expect(HotkeyAgent.status(listing: listing, state: { $0 == 123 ? .active : .starting }) == .active)
}

@Test func loginListenerWaitsForConfigRepairsWithoutRepeatingDiagnostics() throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let marker = directory.appending(component: "listener.pid")
    let config = directory.appending(component: "hotkeys.conf")
    var changes = ["", "cmd - a : if", "cmd - a : if", "cmd - a : true"].makeIterator()
    var errors = [String]()
    var starts = 0
    var session = HotkeySession(marker: marker.path)
    session.report = { errors.append($0) }
    session.pause = {
        let state = try? String(contentsOf: marker, encoding: .utf8)
        #expect(HotkeyAgent.listenerStatus(pid: getpid(), marker: state) == .waitingForConfig)
        if let source = changes.next() {
            try source.write(to: config, atomically: true, encoding: .utf8)
        } else {
            throw HotkeyError("Unexpected extra retry")
        }
    }
    try session.run(
        snapshot: { HotkeyConfiguration.snapshot(explicitPath: config.path) },
        listen: { loaded in
            starts += 1
            #expect(loaded.bindings.values.first == "true")
        })
    #expect(starts == 1)
    #expect(errors.count == 3)
}

@Test func loginListenerWaitsForBothPermissionsAndReadsLatestBindings() throws {
    let marker = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: marker) }
    var requested = [HotkeyPermission]()
    var pauses = 0
    var attempts = [HotkeyPermission.accessibility, .inputMonitoring, .accessibility].makeIterator()
    var session = HotkeySession(marker: marker.path)
    session.report = { _ in }
    session.request = { requested.append($0) }
    var granted = false
    session.granted = { _ in granted }
    session.pause = {
        let state = try? String(contentsOf: marker, encoding: .utf8)
        #expect(HotkeyAgent.listenerStatus(pid: getpid(), marker: state) == .waitingForPermission)
        pauses += 1
        granted = pauses.isMultiple(of: 2)
    }
    try session.run(
        snapshot: { .init(file: configFile, data: Data("cmd - a : echo \(pauses)".utf8)) },
        listen: { config in
            if let permission = attempts.next() {
                granted = false
                try String(getpid()).write(to: marker, atomically: true, encoding: .utf8)
                throw permission
            }
            #expect(config.bindings.values.first == "echo 6")
        })
    #expect(requested == [.accessibility, .inputMonitoring])
    #expect(pauses == 6)
}

@Test func foregroundHotkeysNeverWaitForRepairs() {
    var session = HotkeySession(marker: nil)
    session.request = { _ in }
    session.pause = {
        Issue.record("Unexpected wait")
        throw HotkeyError("Unexpected wait")
    }
    #expect(throws: HotkeyError.self) {
        try session.run(snapshot: { .init(file: configFile, data: nil) }, listen: { _ in Issue.record("Unexpected start") })
    }
    #expect(throws: HotkeyPermission.self) {
        try session.run(
            snapshot: { .init(file: configFile, data: Data("cmd - a : true".utf8)) },
            listen: { _ in
                throw HotkeyPermission.accessibility
            })
    }
}

@Test func loginListenerRetriesUnavailableValidatorWithoutEditingBindings() throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let marker = directory.appending(component: "listener.pid")
    let validator = directory.appending(component: "sh")
    let input = HotkeyConfiguration.Snapshot(file: configFile, data: Data("cmd - a : true".utf8))
    var pauses = 0
    var diagnostics = [String]()
    var starts = 0
    var session = HotkeySession(marker: marker.path, validator: validator)
    session.report = { diagnostics.append($0) }
    session.pause = {
        pauses += 1
        guard pauses <= 20 else { throw HotkeyError("Listener never retried validation") }
        if pauses == 11 {
            let state = try String(contentsOf: marker, encoding: .utf8)
            #expect(HotkeyAgent.listenerStatus(pid: getpid(), marker: state) == .waitingForValidator)
            try FileManager.default.createSymbolicLink(at: validator, withDestinationURL: HotkeyConfiguration.shell)
        }
    }
    try session.run(
        snapshot: { input },
        listen: { config in
            starts += 1
            #expect(config.bindings.values.first == "true")
        })
    #expect(pauses == 20)
    #expect(diagnostics.count == 1)
    #expect(starts == 1)
}

@Test func foregroundValidationReportsInterruptedShellWithoutRetrying() throws {
    let validator = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: validator) }
    try "#!/bin/sh\nkill -TERM $$\n".write(to: validator, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: validator.path)
    let session = HotkeySession(marker: nil, validator: validator)
    #expect(throws: ShellValidatorUnavailable.self) {
        try session.run(
            snapshot: { .init(file: configFile, data: Data("cmd - a : true".utf8)) },
            listen: { _ in Issue.record("Unexpected start") })
    }
}

@Test func onlyRepeatedHotkeysMarkTheChildCommand() {
    let repeated = HotkeyListener.commandEnvironment(["WINCH_READY_FILE": "/test"], isRepeat: true)
    #expect(repeated == ["WINCH_HOTKEY_LOG": "1", "WINCH_HOTKEY_REPEAT": "1"])
    #expect(HotkeyListener.commandEnvironment(repeated, isRepeat: false)["WINCH_HOTKEY_REPEAT"] == nil)
}

@Test func reloadRequiresTheValidatedFileAndContents() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let source = "cmd - t : echo hello"
    try source.write(to: file, atomically: true, encoding: .utf8)
    let revision = try HotkeyConfiguration.load(explicitPath: file.path).revision
    _ = try HotkeyConfiguration.load(explicitPath: file.path, expectedRevision: revision)
    let other = try HotkeyConfiguration(file: configFile, source: source)
    #expect(throws: HotkeyError.self) { try HotkeyConfiguration.load(explicitPath: file.path, expectedRevision: other.revision) }
    try "cmd - t : echo changed".write(to: file, atomically: true, encoding: .utf8)
    #expect(throws: HotkeyError.self) { try HotkeyConfiguration.load(explicitPath: file.path, expectedRevision: revision) }
}
