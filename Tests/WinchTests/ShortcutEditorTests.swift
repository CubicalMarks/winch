import Foundation
import SwiftUI
import Testing

@testable import WinchCLI
@testable import WinchHotkey

@Test func actionControlsRoundTripStarterShortcutsAndAliases() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let file = root.appending(path: "docs/examples/hotkeys.conf")
    let document = try ShortcutFile(file)
    #expect(!document.changed)
    let bindings = document.lines.filter(\.visible)
    #expect(bindings.contains { $0.disabled } && bindings.contains { !$0.disabled })
    let extra = [
        "~/.local/bin/winch increase vertical -step 48 -anchor top -smooth",
        "/usr/local/bin/winch decrease horizontal -step 48",
        "~/.local/bin/winch-switch -hold=cmd -desktop=all -reverse",
        "winch swap last -smooth", "winch alias -prompt", "~/.local/bin/winch focus -alias Work.2_a-b",
        "winch move edge left -smooth", "winch move display down", "winch move desktop prev",
    ]
    for command in bindings.map(\.command) + extra {
        let action = ShortcutAction(command: command)
        #expect(action.kind != .shell, "\(command)")
        #expect(action.command == command)
    }
}

@Test func visibleDesktopsIsAnOptionOnlyForFocusLast() {
    var action = ShortcutAction(command: "winch focus last -visible")
    #expect(action.kind == .focus)
    #expect(action.kind.choices == ShortcutAction.directions + ["last"])
    #expect(action.choice == "last")
    #expect(action.usesVisibleOnly && action.visibleOnly)
    #expect(action.summary == "Focus · Last · Visible desktops only")
    action.visibleOnly = false
    #expect(action.command == "winch focus last")
    action.visibleOnly = true
    #expect(action.command == "winch focus last -visible")
    action.choice = "left"
    #expect(!action.usesVisibleOnly)
    #expect(action.command == "winch focus left")
    #expect(action.details.isEmpty)
    #expect(!ShortcutAction(command: "winch swap last").usesVisibleOnly)
}

@Test func unsupportedCommandsRemainVerbatim() {
    for command in [
        "winch snap", "winch move", "winch grow", "winch shrink", "winch desktop", "winch focus", "winch move edge",
        "open -a Terminal", "winch snap left -gap 8 | cat", "winch snap left -cycle thirds", "winch focus last && echo ok",
        "winch grow horizontal -anchor weird", "winch move right -step -4", "winch-switch -reverse -hold=cmd", "winch  zen",
        "winch focus left -visible", "winch swap last -visible",
        "winch swap", "winch swap center", "winch alias", "winch alias editor", "winch focus -alias",
        "winch focus -alias -oops", "winch focus -alias $HOME", "winch focus -alias my window",
        "winch snap fill -smart", "winch move up -step $(echo 9)", "winch zen # toggle",
    ] {
        let action = ShortcutAction(command: command)
        #expect(action.kind == .shell)
        #expect(action.command == command)
    }
    var snap = ShortcutAction(command: "winch snap left -smart -cycle -gap 8 -smooth")
    snap.choice = "fill"
    #expect(snap.command == "winch snap fill -gap 8 -smooth")
    snap.gap = "-1"
    #expect(!snap.valid)
}

@Test func editingPreservesCommentsAndSymlinks() throws {
    let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(component: "real.conf")
    let link = folder.appending(component: "link.conf")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var fresh = try ShortcutFile(link)
    fresh.append("cmd - a : true")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
    #expect(throws: HotkeyError.self) { try ShortcutFile(link) }
    #expect(throws: HotkeyError.self) { try fresh.save() }
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == file.path)
    let source = "# Keep\r\n\r\n  cmd - a   : echo 'å:b #1'  \r\n# ctrl - b : true"
    try Data(source.utf8).write(to: file)
    var doc = try ShortcutFile(link)
    #expect(doc.lines.count == 4)
    #expect(doc.lines[2].command == "echo 'å:b #1'")
    doc.lines[2].toggle()
    doc.lines[2].toggle()
    #expect(!doc.changed)
    doc.lines[3].toggle()
    doc.append("shift - c : true")
    let saved = try doc.save()
    #expect(try HotkeyConfiguration.load(explicitPath: file.path, expectedRevision: saved.revision).bindings == saved.bindings)
    #expect(!doc.changed)
    #expect(try link.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true)
    let expected = "# Keep\r\n\r\n  cmd - a   : echo 'å:b #1'  \r\nctrl - b : true\r\nshift - c : true\r\n"
    #expect(try Data(contentsOf: file) == Data(expected.utf8))
    // A symlink can change destinations without changing the bytes.
    let other = folder.appending(component: "other.conf")
    try FileManager.default.copyItem(at: file, to: other)
    try FileManager.default.removeItem(at: link)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: other)
    doc.append("alt - d : true")
    #expect(throws: HotkeyError.self) { try doc.save() }
    #expect(try Data(contentsOf: other) == Data(expected.utf8))
}

@Test func editorIdentitySurvivesFirstSaveThroughLinkedDirectory() throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? fm.removeItem(at: folder) }
    let real = folder.appending(component: "real")
    let link = folder.appending(component: "link")
    try fm.createDirectory(at: real, withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: link, withDestinationURL: real)
    let file = real.appending(path: "winch/hotkeys.conf")
    let alias = link.appending(path: "winch/hotkeys.conf")
    let name = ShortcutEditor.portName(for: alias)
    #expect(ShortcutEditor.portName(for: file) == name)
    #expect(ShortcutEditor.portName(for: real.appending(component: "other.conf")) != name)

    var doc = try ShortcutFile(alias)
    doc.append("cmd - a : true")
    try doc.save()
    #expect(ShortcutEditor.portName(for: alias) == name)
    #expect(ShortcutEditor.portName(for: file) == name)
    doc.append("cmd - b : true")
    try doc.save()
    #expect(try String(contentsOf: file, encoding: .utf8) == doc.source)
}

@Test func editingRejectsInvalidOrStaleSaves() throws {
    let file = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let source = "cmd - a : true"
    try Data(source.utf8).write(to: file)
    var doc = try ShortcutFile(file)
    for invalid in ["# disabled", "cmd - a : if", "cmd - a : true\ncommand - a : true"] {
        doc.lines[0].text = invalid
        #expect(throws: HotkeyError.self) { try doc.save() }
        #expect(try Data(contentsOf: file) == Data(source.utf8))
    }
    doc.lines[0].text = "cmd - b : true"
    try Data("external".utf8).write(to: file, options: .atomic)
    #expect(throws: HotkeyError.self) { try doc.save() }
    #expect(try Data(contentsOf: file) == Data("external".utf8))
}

@Test func terminalEditorPreference() {
    #expect(ShortcutFile.editor(["EDITOR": "code --wait", "VISUAL": "nano"]) == "code --wait")
    #expect(ShortcutFile.editor(["EDITOR": " ", "VISUAL": "nvim"]) == "nvim")
    #expect(ShortcutFile.editor([:]) == "vi")
}

@Test func editingCanLocateAnotherInstallationWithoutAllowingReload() throws {
    let file = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let agent: [String: Any] = [
        "Label": HotkeyAgent.label, "WorkingDirectory": "/tmp",
        "ProgramArguments": ["/different/winch-hotkey", "-config", "my.conf"],
    ]
    try PropertyListSerialization.data(fromPropertyList: agent, format: .xml, options: 0).write(to: file)
    #expect(try HotkeyAgent.configPath(for: file, forEditing: true) == "/tmp/my.conf")
    #expect(throws: HotkeyError.self) { try HotkeyAgent.configPath(for: file) }
}

@Test func switchingAlternativesRequiresMatchingConfirmation() throws {
    let file = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    var doc = try ShortcutFile(file)
    doc.append("ctrl + alt - space : winch snap center")
    doc.append("# option + control - space : open -a Terminal")
    let first = doc.lines[0].id
    let second = doc.lines[1].id
    let source = doc.source
    #expect(throws: HotkeyError.self) { try doc.setEnabled(true, id: second) }
    #expect(throws: HotkeyError.self) { try doc.setEnabled(true, id: second, replacing: UUID()) }
    #expect(doc.source == source)
    try doc.setEnabled(true, id: second, replacing: first)
    #expect(doc.source == "# ctrl + alt - space : winch snap center\noption + control - space : open -a Terminal\n")
    try doc.setEnabled(true, id: first, replacing: second)
    #expect(doc.source == source)
    doc.lines[1].text = "# ctrl + alt - space : if"
    let invalid = doc.source
    #expect(throws: HotkeyError.self) { try doc.setEnabled(true, id: second, replacing: first) }
    #expect(doc.source == invalid)
    try doc.setEnabled(false, id: first)
    try doc.setEnabled(false, id: first)
    #expect(doc.lines.allSatisfy { $0.disabled })
}

@Test func inlineCaptureKeepsTheOriginalModifiersUntilKeyRelease() throws {
    let chord = try #require(Hotkey(description: "ctrl + alt - space"))
    let plain = try #require(Hotkey(description: "space"))
    let other = try #require(Hotkey(description: "a"))
    var capture = ShortcutCapture()
    #expect(capture.receive(.flagsChanged, key: chord, isRepeat: false) == .pass)
    #expect(capture.keys.held == chord.modifiers)
    #expect(capture.receive(.keyDown, key: chord, isRepeat: false) == .consume)
    #expect(capture.receive(.flagsChanged, key: plain, isRepeat: false) == .pass)
    #expect(capture.receive(.keyDown, key: plain, isRepeat: true) == .consume)
    #expect(capture.receive(.keyDown, key: other, isRepeat: false) == .consume)
    #expect(capture.receive(.keyUp, key: other, isRepeat: false) == .consume)
    #expect(capture.keys.key == chord)
    #expect(capture.receive(.keyUp, key: plain, isRepeat: false) == .accept(chord))
}

@Test func inlineCaptureCancelsOnlyOnPlainEscape() throws {
    let escape = try #require(Hotkey(description: "escape"))
    let modified = try #require(Hotkey(description: "cmd - escape"))
    var capture = ShortcutCapture()
    #expect(capture.receive(.keyDown, key: escape, isRepeat: true) == .consume)
    #expect(capture.receive(.keyUp, key: escape, isRepeat: false) == .consume)
    #expect(capture.receive(.keyDown, key: escape, isRepeat: false) == .cancel)
    #expect(capture.receive(.keyDown, key: modified, isRepeat: false) == .consume)
    #expect(capture.receive(.keyUp, key: escape, isRepeat: false) == .accept(modified))
}

@Test func onlyNewShortcutsArmOnceAfterWindowFocus() {
    var start = ShortcutAutoStart()
    #expect(start.take(isNew: false, active: true, windowFocused: true) == false)
    #expect(start.take(isNew: true, active: false, windowFocused: true) == false)
    #expect(start.take(isNew: true, active: true, windowFocused: false) == false)
    #expect(start.take(isNew: true, active: true, windowFocused: true) == true)
    #expect(start.take(isNew: true, active: false, windowFocused: false) == false)
    #expect(start.take(isNew: true, active: true, windowFocused: true) == false)
}

@Test func graphicalSnapChoicesMatchFirstSnapFrames() throws {
    #expect(Set(SnapPreview.allCases.map(\.rawValue)) == Set(ShortcutAction.Kind.snap.choices))
    for preview in SnapPreview.allCases {
        let command = try #require(SnapCommand(arguments: [preview.rawValue]))
        let actual = command.frame(in: SnapPreview.screen, from: SnapPreview.column)
        #expect(actual == preview.frame, "\(preview.rawValue)")
    }
}

@Test func conflictSummariesDescribeTheExistingCommand() {
    #expect(ShortcutAction(command: "winch summon").summary == "Summon")
    let snap = ShortcutAction(command: "~/.local/bin/winch snap topRight -gap 8 -smooth")
    #expect(snap.summary == "Snap · Top Right · 8 pt gap  ·  Smooth")
    let shell = "open -a Terminal && echo done"
    #expect(ShortcutAction(command: shell).summary == shell)
}

@Test func directionChoicesRoundTripThroughTheCLI() throws {
    for kind in [ShortcutAction.Kind.focus, .swap, .move] {
        for choice in kind.choices {
            var action = ShortcutAction(kind)
            action.choice = choice
            let arguments = action.command.split(separator: " ").dropFirst().map(String.init)
            #expect(WindowCommand(arguments: arguments) != nil)
            #expect(ShortcutAction(command: action.command).choice == choice)
        }
    }
}

@Test func changingMoveDestinationKeepsTheDirection() {
    for direction in ShortcutAction.directions {
        #expect(MoveDestination.edge.switching(from: direction) == "edge " + direction)
        #expect(MoveDestination.display.switching(from: "edge " + direction) == "display " + direction)
        #expect(MoveDestination.step.switching(from: "display " + direction) == direction)
    }
    #expect(MoveDestination.desktop.switching(from: "left") == "desktop prev")
    #expect(MoveDestination.desktop.switching(from: "right") == "desktop next")
    #expect(MoveDestination.step.switching(from: "desktop prev") == "left")
    #expect(MoveDestination.step.switching(from: "desktop next") == "right")
}

@Test func shortcutRowEditsRefreshParsedValuesAndKeepIdentity() throws {
    var line = ShortcutFile.Line(text: "ctrl - a : winch focus left", ending: "\r\n")
    let id = line.id
    #expect(line.action.kind == .focus)
    line.text = "  # cmd - b : winch move edge right"
    #expect(line.disabled && line.visible)
    #expect(line.key == Hotkey(description: "cmd - b"))
    #expect(line.action.choice == "edge right")
    line.toggle()
    #expect(!line.disabled)
    #expect(line.action.command == "winch move edge right")
    line.text = "cmd - c : echo 'a:b'"
    #expect(line.action.kind == .shell)
    #expect(line.command == "echo 'a:b'")
    #expect(line.id == id && line.ending == "\r\n")
}

@MainActor @Test func editingPinsTheOriginalShortcutAndProtectsTheDraftOnQuit() throws {
    _ = NSApplication.shared
    let editor = try ShortcutEditor(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    let line = ShortcutFile.Line(text: "ctrl - a : winch focus left", ending: "")
    #expect(editor.applicationShouldTerminate(.shared) == .terminateNow)
    editor.edit(line)
    #expect(editor.applicationShouldTerminate(.shared) == .terminateCancel)
    editor.selection.id = UUID()
    #expect(editor.highlightID == line.id)
    editor.duplicate(line)
    #expect(editor.highlightID == nil)
    editor.draft = nil
    #expect(editor.highlightID == line.id)
}

@Test func keyboardSelectionFollowsFilteredRowsAndStopsAtEdges() {
    let rows = ["a : echo a", "# b : echo b", "c : echo c"].map { ShortcutFile.Line(text: $0, ending: "") }
    var selection = ShortcutSelection()
    selection.move(up: false, in: rows)
    #expect(selection.id == rows[0].id)
    selection.move(up: true, in: rows)
    #expect(selection.id == rows[0].id)
    selection.move(up: false, in: rows)
    #expect(selection.id == rows[1].id)
    selection.move(up: true, in: [rows[0], rows[2]])
    #expect(selection.id == rows[2].id)
    selection.move(up: false, in: rows)
    #expect(selection.id == rows[2].id)
    selection.move(up: true, in: rows)
    #expect(selection.id == rows[1].id)
    selection.move(up: false, in: [])
    #expect(selection.id == nil)
}

@Test func removingShortcutSelectsNextVisibleRowOrPreviousAtEnd() {
    let rows = ["a : echo a", "# b : echo b", "c : echo c"].map { ShortcutFile.Line(text: $0, ending: "") }
    var selection = ShortcutSelection(id: rows[0].id)
    selection.removing(rows[0].id, from: [rows[0], rows[2]])
    #expect(selection.id == rows[2].id)
    selection.removing(rows[2].id, from: rows)
    #expect(selection.id == rows[1].id)
    selection.removing(rows[1].id, from: [rows[1]])
    #expect(selection.id == nil)
}

@Test func switchingEditorModesPreservesIndependentEdits() {
    var draft = ShortcutDraft(action: ShortcutAction(command: "winch snap left -gap 8"))
    draft.shellMode = true
    #expect(draft.action.shell == "winch snap left -gap 8")
    draft.action.shell = "open ~/"
    draft.shellMode = false
    #expect(draft.action.gap == "8")
    draft.action.choice = "right"
    draft.shellMode = true
    #expect(draft.action.command == "open ~/")
    draft.shellMode = false
    #expect(draft.action.command == "winch snap right -gap 8")
}

@MainActor @Test func shortcutGroupsDefineNavigationWithoutReorderingTheFile() throws {
    _ = NSApplication.shared
    let editor = try ShortcutEditor(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    for text in [
        "# Notes", "a : winch grow horizontal", "b : open ~/", "# c : winch shrink vertical", "d : winch snap left", "e : echo hi",
    ] {
        editor.document.append(text)
    }
    let source = editor.document.source
    #expect(editor.groups.map(\.id) == ["Resize", "Shell Commands", "Snap"])
    #expect(editor.results.map(\.shortcut) == ["a", "c", "b", "e", "d"])
    editor.query = "winch"
    editor.moveSelection(up: false)
    editor.moveSelection(up: false)
    #expect(editor.selectedLine?.shortcut == "c")
    editor.moveSelection(up: false)
    #expect(editor.selectedLine?.shortcut == "d")
    editor.query = ""
    #expect(editor.document.source == source)
}

@MainActor @Test func shortcutRowsSurviveFilteringAndEdits() throws {
    _ = NSApplication.shared
    let editor = try ShortcutEditor(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    for i in 0..<40 { editor.document.append("cmd - a : echo \(i)") }
    func rows() -> ShortcutRows {
        ShortcutRows(groups: editor.groups, lines: editor.results, highlightID: editor.highlightID, editor: editor)
    }
    let host = NSHostingView(rootView: rows())
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = host
    // Compare the label column only. Native switches can animate independently.
    func snapshot(_ query: String) throws -> Data {
        editor.query = query
        host.rootView = rows()
        host.layoutSubtreeIfNeeded()
        let rect = CGRect(x: 0, y: 0, width: 520, height: 616)
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: rect))
        host.cacheDisplay(in: rect, to: bitmap)
        return try #require(bitmap.tiffRepresentation)
    }
    let initial = try snapshot("")
    #expect(try snapshot("echo 3") != initial)
    let empty = try snapshot("no matches")
    #expect(try snapshot("echo 30") != empty)
    #expect(try snapshot("") == initial)
    editor.document.lines[0].text = "cmd - a : echo updated"
    #expect(try snapshot("") != initial)
}

@MainActor @Test func editorOnlyConfirmsTheLatestReload() throws {
    let editor = try ShortcutEditor(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    func reply(_ request: String, applied: Bool) {
        editor.reloadFinished(Notification(name: HotkeyAgent.reply, object: request, userInfo: ["applied": applied]))
    }
    editor.awaitReload("first")
    editor.awaitReload("second")
    reply("first", applied: true)
    #expect(editor.message == "Reloading…")
    reply("second", applied: false)
    #expect(editor.message == "Reload failed")
    editor.awaitReload("third")
    reply("third", applied: true)
    #expect(editor.message == "Shortcuts reloaded")
}
