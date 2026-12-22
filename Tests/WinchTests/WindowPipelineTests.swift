import CoreGraphics
import Foundation
import Testing

@testable import Winch
@testable import WinchCLI

private func pipeline(_ args: [String], _ text: String) throws -> WindowPipeline {
    let pipe = Pipe()
    try pipe.fileHandleForWriting.write(contentsOf: Data(text.utf8))
    try pipe.fileHandleForWriting.close()
    return try WindowPipeline(arguments: args, fd: pipe.fileHandleForReading.fileDescriptor)
}

@Test func pipelineReadsThroughEOFAndDiscardsDuplicatesInOrder() throws {
    let pipe = Pipe()
    DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(50)) {
        pipe.fileHandleForWriting.write(Data("23\n4\n23\n1".utf8))
        pipe.fileHandleForWriting.closeFile()
    }
    let input = try WindowPipeline(arguments: ["snap", "left"], fd: pipe.fileHandleForReading.fileDescriptor)
    #expect(input.ids == [23, 4, 1])
    #expect(try pipeline(["undo"], "").ids == [])
    #expect(try pipeline(["focus"], "7\n7\n").ids == [7])
    #expect(throws: WinchError.self) { try pipeline(["focus"], "7\n2\n") }
    #expect(throws: WinchError.self) { try pipeline(["focus"], "") }
}

@Test(arguments: ["x", "0", "-1", "+1", "4294967296", "\n", "3 4", "5\tSafari", "2\n\n", "1.5"])
func invalidLineRejectsWholeSelection(_ line: String) {
    #expect(throws: WinchError.self) { try pipeline(["snap", "fill"], "4\n" + line) }
}

@Test func explicitTargetsAndOrdinaryShortcuts() throws {
    let fd = open("/dev/null", O_RDONLY)
    defer { close(fd) }
    #expect(try WindowPipeline(arguments: ["move", "center"], fd: fd).ids == nil)
    #expect(try pipeline(["move", "left", "-focused"], "bad").ids == nil)
    #expect(try pipeline(["focus", "-id", "77"], "bad").ids == [77])
    #expect(try pipeline(["focus", "left"], "bad").ids == nil)
    #expect(try pipeline(["zen"], "bad").ids == nil)
    #expect(throws: WinchError.self) { try WindowInput.automatic.resolve(fd: -1) }
    for args in [
        ["undo", "-id", "0"], ["focus", "left", "-id", "1"], ["snap", "left", "-focused", "-id", "5"],
        ["inspect", "-id", "1", "-id", "2"], ["zen", "-id", "1"],
    ] {
        #expect(throws: WinchError.self) { try pipeline(args, "1") }
    }
}

@Test func batchesReportFailuresAndContinue() {
    var attempts: [UInt32] = []
    var failures: [String] = []
    let status = WindowPipeline.batch(
        [2, 4, 8], report: { failures.append($0) },
        perform: { id throws(WinchError) in
            attempts.append(id)
            if id == 4 { throw WinchError("Window unavailable.") }
        })
    #expect(status == 1)
    #expect(attempts == [2, 4, 8])
    #expect(failures == ["Window 4: Window unavailable."])
}

@Test func applicationFiltersMatchBeforeReadingWindows() throws {
    let query = try #require(WindowQuery(arguments: ["find", "-app", "Editor", "-bundle", "org.editor", "-title", "Document"]))
    #expect(query.matchesApplication(name: "EDITOR", bundleID: "org.editor"))
    #expect(!query.matchesApplication(name: "Editor Pro", bundleID: "org.editor"))
    #expect(!query.matchesApplication(name: "Editor", bundleID: "org.Editor"))
    #expect(!query.matchesApplication(name: "Editor", bundleID: nil))
    let nameOnly = try #require(WindowQuery(arguments: ["list", "-app", "Editor"]))
    #expect(nameOnly.matchesApplication(name: "editor", bundleID: nil))
}

@Test func discoveryMatchesAllFiltersAndEscapesMetadata() throws {
    let row = WindowInfo(
        id: 12, pid: 55, app: "Editor", bundle: "org.editor", title: "A\tB\nC\\D\r\"",
        frame: .init(x: -10, y: 20, width: 600, height: 400), display: 2, desktop: 3, focused: true, visible: true,
        hidden: false, minimized: false, fullscreen: nil)
    let query = try #require(
        WindowQuery(arguments: [
            "find", "-app", "editor", "-title", "b", "-pid", "55", "-bundle", "org.editor", "-display", "2", "-desktop", "3", "-visible",
        ]))
    #expect(query.matches(row))
    #expect(try query.run([row]) == 0)
    #expect(query.pid == 55)
    #expect(query.includeInactive)
    #expect(WindowQuery.tsv(row) == "12\tEditor\tA\\tB\\nC\\\\D\\r\"")
    let data = Data(try WindowQuery.json([row]).utf8)
    let rows = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    #expect(rows.first?["title"] as? String == row.title)
    #expect((rows.first?["frame"] as? [String: Int])?["x"] == -10)
    for args in [
        ["-app", "Edit"], ["-title", "X"], ["-bundle", "org.Editor"], ["-app", "Editor", "-hidden"], ["-minimized"], ["-pid", "56"],
        ["-desktop", "4"], ["-display", "1"],
    ] {
        #expect(WindowQuery(arguments: ["list"] + args)?.matches(row) == false)
    }
    for args in [
        ["-pid", "0"], ["-display", "abc"], ["-app"], ["-json"], ["-title", ""], ["-app", "A", "-app", "B"], ["-hidden", "-hidden"],
    ] {
        #expect(WindowQuery(arguments: ["find"] + args) == nil)
    }
    let untitled = WindowInfo(
        id: 3, pid: 42, app: "Shell", bundle: nil, title: nil, frame: nil, display: nil, desktop: nil,
        focused: false, visible: false, hidden: true, minimized: nil, fullscreen: nil)
    for command in ["list", "find"] {
        #expect(WindowQuery(arguments: [command])?.includeInactive == false)
        let all = try #require(WindowQuery(arguments: [command, "-desktop", "all"]))
        #expect(all.includeInactive)
        #expect(all.matches(row))
        #expect(all.matches(untitled))
        let limited = try #require(WindowQuery(arguments: [command, "-desktop", "all", "-display", "1"]))
        #expect(!limited.matches(row))
        #expect(WindowQuery(arguments: [command, "-desktop", "all", "-desktop", "3"]) == nil)
    }
    #expect(WindowQuery.tsv(untitled) == "3\tShell\t")
    #expect(WindowQuery(arguments: ["find", "-title", "Shell"])?.matches(untitled) == false)
    #expect(WindowQuery(arguments: ["find", "-hidden"])?.matches(untitled) == true)
}

@Test func targetedDesktopMovesCanStartOnInactiveSpaces() throws {
    let displays: [[String: Any]] = [
        [
            "Display Identifier": "Main", "Current Space": ["id64": UInt64(1)],
            "Spaces": (1...3).map { ["id64": UInt64($0), "type": 0] as [String: Any] },
        ]
    ]
    for (direction, id) in [(SpaceSelection.previous, UInt64(1)), (.next, UInt64(3))] {
        let target = try Spaces.moveDestination(.selection(direction), from: 2, in: displays, requireActive: false)
        #expect(target.id == id)
        #expect(throws: WinchError.self) { try Spaces.moveDestination(.selection(direction), from: 2, in: displays) }
    }
}

@Test func fileRedirectionAndReadErrorsDoNotSelectFocus() throws {
    let file = try FileHandle(forReadingFrom: URL(fileURLWithPath: #filePath))
    defer { try? file.close() }
    #expect(throws: WinchError.self) { try WindowInput.automatic.resolve(fd: file.fileDescriptor) }
    let pipe = Pipe()
    #expect(throws: WinchError.self) { try WindowInput.automatic.resolve(fd: pipe.fileHandleForWriting.fileDescriptor) }
}

@Test(arguments: [
    ["inspect", "-json"], ["move", "desktop", "2"], ["increase", "vertical"], ["decrease", "horizontal"], ["snap", "left"], ["summon"],
    ["undo"],
])
func multipleTargetsAreAccepted(_ args: [String]) throws {
    #expect(try pipeline(args, "12\n7\n12").ids == [12, 7])
}

@Test func streamSocketSuppliesIDsAndNeverDefaultsToFocus() throws {
    var pair = [Int32](repeating: -1, count: 2)
    try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
    defer {
        close(pair[0])
        close(pair[1])
    }
    try #require(write(pair[1], "42\n7\n", 5) == 5)
    try #require(shutdown(pair[1], SHUT_WR) == 0)
    #expect(try WindowInput.automatic.resolve(fd: pair[0]) == [42, 7])
    #expect(try WindowInput.automatic.resolve(fd: pair[0]) == [])
}

@Test func datagramSocketCannotTargetFocus() throws {
    var pair = [Int32](repeating: -1, count: 2)
    try #require(socketpair(AF_UNIX, SOCK_DGRAM, 0, &pair) == 0)
    defer {
        close(pair[0])
        close(pair[1])
    }
    #expect(throws: WinchError.self) { try WindowInput.automatic.resolve(fd: pair[0]) }
}

@Test func discoveryKeepsSmallWindowsThatNavigationSkips() {
    func window(_ width: CGFloat, _ height: CGFloat, forNavigation: Bool = false) -> Window? {
        let info: [String: Any] = [
            kCGWindowLayer as String: 0, kCGWindowOwnerPID as String: pid_t(7), kCGWindowNumber as String: CGWindowID(42),
            kCGWindowBounds as String: CGRect(x: 0, y: 0, width: width, height: height).dictionaryRepresentation,
        ]
        return Window(info: info, forNavigation: forNavigation)
    }
    #expect(window(50, 300)?.id == 42)
    #expect(window(300, 40)?.id == 42)
    #expect(window(0, 300) == nil)
    #expect(window(50, 300, forNavigation: true) == nil)
    #expect(window(300, 40, forNavigation: true) == nil)
    #expect(window(51, 51, forNavigation: true)?.id == 42)
}

@Test @MainActor func queryExitStatusesDistinguishErrorsFromNoMatches() throws {
    for command in ["find", "list"] {
        let query = try #require(WindowQuery(arguments: [command]))
        let error: Int32 = command == "find" ? 2 : 1
        #expect(try query.run([]) == (command == "find" ? 1 : 0))
        #expect(WinchEntryPoint.run(arguments: [command]) { _ in false } == error)
        #expect(
            WinchEntryPoint.run(arguments: [command, "-desktop", "bad"]) { _ in
                Issue.record("Unexpected permission request")
                return false
            } == error)
    }
}

@Test @MainActor func explicitDesktopQueriesFailWhenSpacesAreUnavailable() {
    for selector in ["all", "2"] {
        func run(_ command: String) -> Int32 {
            WinchEntryPoint.run(arguments: [command, "-desktop", selector], accessibility: { _ in true }, loadSpaces: { nil })
        }
        #expect(run("find") == 2)
        #expect(run("list") == 1)
    }
}

@Test func smoothCombinesWithSelectorsAndGeometryOptions() throws {
    for args in [
        ["move", "center"], ["move", "edge", "left"], ["move", "display", "right"], ["move", "up", "-step", "40", "-force"],
        ["summon"], ["snap", "fill"], ["increase", "horizontal", "-anchor", "right"], ["decrease", "vertical"], ["undo"],
    ] {
        #expect(try pipeline(args, "1").smoothMilliseconds == 0)
        #expect(try pipeline(args + ["-smooth"], "1").smoothMilliseconds == 80)
        #expect(try pipeline(args + ["-smooth", "0"], "1").smoothMilliseconds == 0)
    }
    let input = try pipeline(["snap", "left", "-cycle", "-smooth", "500", "-gap", "8"], "2\n3")
    #expect(input.smoothMilliseconds == 500)
    #expect(input.ids == [2, 3])
    let explicit = try pipeline(["undo", "-smooth", "-id", "7"], "bad")
    #expect(explicit.smoothMilliseconds == 80)
    #expect(explicit.ids == [7])
}

@Test func smoothRejectsInvalidDurationsAndUnsupportedCommands() {
    for args in [
        ["undo", "-smooth", "501"], ["summon", "-smooth", "-1"], ["move", "right", "-smooth", "1.5"],
        ["undo", "-smooth", "+1"], ["snap", "left", "-smooth", "fast"], ["snap", "left", "-smooth", "0", "-smooth"],
        ["inspect", "-smooth"], ["focus", "last", "-smooth"], ["focus", "-smooth"], ["zen", "-smooth"],
        ["move", "desktop", "next", "-smooth"], ["move", "desktop", "2", "-smooth", "0"],
    ] {
        #expect(throws: WinchError.self) { try pipeline(args, "1") }
    }
}

@Test(arguments: WindowAction.allCases)
func windowActionsRespectSelectorsAndPipes(_ action: WindowAction) throws {
    let name = action.rawValue
    let input = try pipeline([name], "7\n3\n7\n")
    #expect(WindowCommand(arguments: [name]) == .manage(action))
    #expect(input.ids == [7, 3])
    #expect(try pipeline([name, "-id", "4"], "bad").ids == [4])
    #expect(try pipeline([name, "-focused"], "bad").ids == nil)
    #expect(try pipeline([name], "").ids == [])
    #expect(throws: WinchError.self) { try pipeline([name, "-smooth"], "") }
    #expect(throws: WinchError.self) { try pipeline([name, "extra"], "") }
    #expect(CommandHelp(rawValue: name)?.text.contains("-focused") == true)
}

@Test(arguments: ["hide", "unhide", "quit", "close"])
func batchesSkipSiblingsOnlyAfterResolvingAnAppTarget(_ name: String) throws {
    let input = try pipeline([name], "1\n2\n3\n4\n")
    let ids = try #require(input.ids)
    let windows = ids.map { WindowIdentity(pid: $0 == 4 ? 20 : 10, id: $0, launchedAt: .distantPast) }
    var resolved: [UInt32] = []
    var performed: [UInt32] = []
    let status = input.runTargets(
        ids, identities: Dictionary(uniqueKeysWithValues: zip(ids, windows)),
        resolve: { window throws(WinchError) in
            resolved.append(window.id)
            if window.id == 1 { throw WinchError.windowGone }
            return window.id
        }, perform: { performed.append($0) })
    #expect(status == 1)
    #expect(resolved == (name == "close" ? ids : [1, 2, 4]))
    #expect(performed == (name == "close" ? [2, 3, 4] : [2, 4]))
}

@Test(arguments: [false, true, nil] as [Bool?])
func closeSkipsOnlyExplicitlyDisabledButtons(_ enabled: Bool?) {
    var pressed = false
    let accepted = AccessibleWindow.pressCloseButton(enabled: enabled) {
        pressed = true
        return .success
    }
    #expect(pressed == (enabled != false))
    #expect(accepted == pressed)
}
