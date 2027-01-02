import ApplicationServices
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

@Test func aliasTakesOneDistinctWindowAndOverridesPipedInput() throws {
    #expect(try pipeline(["alias", "work.1"], "7\n7\n").ids == [7])
    for command in [["focus"], ["snap", "left"], ["inspect"], ["geometry"], ["close"]] {
        let target = try pipeline(command + ["-alias", "work.1"], "invalid")
        #expect(target.alias == "work.1" && !target.usesFocus)
    }
    for input in ["", "7\n8\n"] {
        #expect(throws: WinchError.self) { try pipeline(["alias", "work"], input) }
    }
    for args in [
        ["alias", ""], ["alias", "two words"], ["alias", "-bad"], ["alias", "a", "-smooth"],
        ["focus", "last", "-alias", "a"], ["snap", "left", "-alias", "a", "-id", "7"],
        ["undo", "-focused", "-alias", "a"], ["close", "-alias", "a", "-alias", "b"],
    ] {
        #expect(throws: WinchError.self) { try pipeline(args, "7") }
    }
}

@Test func finderScrollAreaDoesNotMaskAClosedWindow() {
    let target = WindowIdentity(pid: 1, id: 7, launchedAt: .distantPast)
    let lingering = [kCGWindowOwnerPID as String: target.pid] as [String: Any]
    var visible = lingering
    visible[kCGWindowIsOnscreen as String] = true
    let finder: [String?] = [kAXScrollAreaRole]
    #expect(target.missingWindow(serverWindows: [visible], unidentifiedRoles: finder) == .unknown)
    #expect(target.missingWindow(serverWindows: [lingering], unidentifiedRoles: finder) == .offscreen)
    #expect(target.missingWindow(serverWindows: [], unidentifiedRoles: finder) == .gone)
    #expect(target.missingWindow(serverWindows: [], unidentifiedRoles: []) == .gone)
    #expect(target.missingWindow(serverWindows: nil, unidentifiedRoles: finder) == .unknown)
    for roles: [String?]? in [nil, [nil], [kAXWindowRole, kAXScrollAreaRole]] {
        #expect(target.missingWindow(serverWindows: [], unidentifiedRoles: roles) == .unknown)
        #expect(target.missingWindow(serverWindows: [lingering], unidentifiedRoles: roles) == .unknown)
    }
}

@Test func reusedWindowIDInvalidatesOnlyAliasesForTheOldOwner() {
    let old = WindowIdentity(pid: 1, id: 7, launchedAt: .distantPast)
    let relaunched = WindowIdentity(pid: 1, id: 7, launchedAt: .distantFuture)
    let key = kCGWindowOwnerPID as String
    #expect(old.missingWindow(serverWindows: [[key: pid_t(2)]], unidentifiedRoles: nil) == .gone)
    var aliases = ["editor": old, "second": old, "work": relaunched]
    WindowAlias.discard([old], from: &aliases)
    #expect(aliases == ["work": relaunched])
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

@Test func inspectJSONShapeFollowsRequestedIDs() throws {
    let row = WindowInfo(
        id: 7, pid: 42, app: "Editor", bundle: nil, title: nil, frame: nil, display: nil, desktop: nil,
        focused: true, visible: true, hidden: false, minimized: false, fullscreen: false)
    let object = try WindowQuery.json(row)

    func check(_ ids: [UInt32], output: [String], status: Int32) throws {
        var lines: [String] = []
        var errors: [String] = []
        let result = try WindowQuery.inspect(
            requested: ids, windows: [7: row], asJSON: true, write: { lines.append($0) }, report: { errors.append($0) })
        #expect(lines == output)
        #expect(result == status)
        #expect(errors == (ids.contains(8) ? ["Window 8: Window unavailable."] : []))
    }

    try check([7], output: [object], status: 0)
    try check([8, 7], output: ["[\(object)]"], status: 1)
    try check([8], output: [], status: 1)
    try check([], output: ["[]"], status: 0)
}

@Test func discoveryRetriesOnlyCannotCompleteOnce() {
    func check(_ first: AXError, retry: Bool = true, then second: AXError = .noValue, calls: Int, empty: Bool) {
        var attempts = 0
        let windows = Desktop.readWindowList(budget: nil, retryCannotComplete: retry) { _ in
            attempts += 1
            return attempts == 1 ? first : second
        }
        #expect(attempts == calls)
        #expect(empty ? windows?.isEmpty == true : windows == nil)
    }
    check(.cannotComplete, calls: 2, empty: true)
    check(.cannotComplete, then: .cannotComplete, calls: 2, empty: false)
    check(.cannotComplete, retry: false, calls: 1, empty: false)
    check(.attributeUnsupported, calls: 1, empty: false)
    check(.noValue, calls: 1, empty: true)
}

@Test func appReadsKeepEmptyResultsInRequestOrder() {
    let pids = [42, 17, 91, 8, 24, 76]
    let windows = readApps(pids) { pid in pid == 17 ? [] : [pid] }
    #expect(windows == [[42], [], [91], [8], [24], [76]])
}

@Test func applicationFiltersMatchBeforeReadingWindows() throws {
    let query = try #require(try WindowQuery(arguments: ["find", "-app", "Editor", "-bundle", "org.editor", "-title", "Document"]))
    #expect(query.matchesApplication(name: "EDITOR", bundleID: "org.editor"))
    #expect(query.matchesApplication(name: "Editor Pro", bundleID: "org.editor"))
    #expect(!query.matchesApplication(name: "Editor", bundleID: "org.Editor"))
    #expect(!query.matchesApplication(name: "Editor", bundleID: nil))
    let nameOnly = try #require(try WindowQuery(arguments: ["list", "-app", "Editor"]))
    #expect(nameOnly.matchesApplication(name: "editor", bundleID: nil))
}

@Test(arguments: ["find", "list"])
func windowSearch(command: String) throws {
    func window(_ id: UInt32, _ app: String, _ title: String? = nil) -> WindowInfo {
        WindowInfo(
            id: id, pid: 42, app: app, bundle: nil, title: title, frame: nil, display: nil, desktop: nil,
            focused: false, visible: true, hidden: false, minimized: false, fullscreen: nil)
    }
    let rows = [window(1, "Google Chrome", "GitHub?"), window(2, "Safari", "Chrome"), window(3, "Chrome")]
    func ids(_ args: String...) throws -> [UInt32] {
        let query = try #require(try WindowQuery(arguments: [command] + args))
        return query.results(rows).map { $0.id }
    }
    #expect(try ids("-visible", "chROme") == [1, 2, 3])
    #expect(try ids("-app", "chr") == [1, 3])
    #expect(try ids("chrome", "-app", "saf") == [2])
    #expect(try ids("-app", "chrome", "-exact") == [3])
    #expect(try ids("-exact", "chrome") == [2, 3])
    #expect(try ids("-title", "hub?") == [1])
    #expect(try ids("*chrome*") == [])
    #expect(try ids("-regex", "-app", "^(google|safari)", "-title", "hub|^chr") == [1, 2])
    #expect(try ids("-fuzzy", "-app", "gchr", "-title", "gthb") == [1])
    #expect(try ids("-fuzzy", "rhcg") == [])
    let fuzzy = try #require(try WindowQuery(arguments: [command, "-fuzzy", "term"]))
    let folded = try #require(try WindowQuery(arguments: [command, "-fuzzy", "STRASSE"]))
    #expect(folded.matches(window(7, "Straße")))
    let ranked = [
        window(1, "T___e___r___m"), window(2, "iTerm2"), window(3, "Terminal"),
        window(4, "Shell", "Term"), window(5, "Terminal"), window(6, "Te rm"),
    ]
    #expect(fuzzy.results(ranked).map { $0.id } == [4, 3, 5, 2, 6, 1])
    #expect(throws: WinchError(#"Invalid regular expression: "[""#)) {
        try WindowQuery(arguments: [command, "-regex", "-title", "["])
    }
    for args in [["a", "b"], [""], ["-unknown"], ["-exact", "-fuzzy", "x"], ["-fuzzy", "-visible"]] {
        #expect(try WindowQuery(arguments: [command] + args) == nil)
    }
}

@Test func discoveryMatchesAllFiltersAndEscapesMetadata() throws {
    let row = WindowInfo(
        id: 12, pid: 55, app: "Editor", bundle: "org.editor", title: "A\tB\nC\\D\r\"",
        frame: .init(x: -10, y: 20, width: 600, height: 400), display: 2, desktop: 3, focused: true, visible: true,
        hidden: false, minimized: false, fullscreen: nil)
    let query = try #require(
        try WindowQuery(arguments: [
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
        ["-exact", "-app", "Edit"], ["-title", "X"], ["-bundle", "org.Editor"], ["-app", "Editor", "-hidden"], ["-minimized"],
        ["-pid", "56"],
        ["-desktop", "4"], ["-display", "1"],
    ] {
        #expect(try WindowQuery(arguments: ["list"] + args)?.matches(row) == false)
    }
    for args in [
        ["-pid", "0"], ["-display", "abc"], ["-app"], ["-json"], ["-title", ""], ["-app", "A", "-app", "B"], ["-hidden", "-hidden"],
    ] {
        #expect(try WindowQuery(arguments: ["find"] + args) == nil)
    }
    let untitled = WindowInfo(
        id: 3, pid: 42, app: "Shell", bundle: nil, title: nil, frame: nil, display: nil, desktop: nil,
        focused: false, visible: false, hidden: true, minimized: nil, fullscreen: nil)
    for command in ["list", "find"] {
        #expect(try WindowQuery(arguments: [command])?.includeInactive == false)
        let all = try #require(try WindowQuery(arguments: [command, "-desktop", "all"]))
        #expect(all.includeInactive)
        #expect(all.matches(row))
        #expect(all.matches(untitled))
        let limited = try #require(try WindowQuery(arguments: [command, "-desktop", "all", "-display", "1"]))
        #expect(!limited.matches(row))
        #expect(try WindowQuery(arguments: [command, "-desktop", "all", "-desktop", "3"]) == nil)
    }
    #expect(WindowQuery.tsv(untitled) == "3\tShell\t")
    #expect(try WindowQuery(arguments: ["find", "-title", "Shell"])?.matches(untitled) == false)
    #expect(try WindowQuery(arguments: ["find", "-hidden"])?.matches(untitled) == true)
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

@Test func inspectAndDesktopMovesAcceptMultipleTargets() throws {
    #expect(try pipeline(["inspect", "-json"], "12\n7").ids == [12, 7])
    #expect(try pipeline(["move", "desktop", "2"], "12\n7").ids == [12, 7])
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
    #expect(window(300, 50, forNavigation: true) == nil)
    #expect(window(300, 40, forNavigation: true) == nil)
    #expect(window(51, 51, forNavigation: true)?.id == 42)
}

@Test @MainActor func queryExitStatusesDistinguishErrorsFromNoMatches() throws {
    for command in ["find", "list"] {
        let query = try #require(try WindowQuery(arguments: [command]))
        let error: Int32 = command == "find" ? 2 : 1
        #expect(try query.run([]) == (command == "find" ? 1 : 0))
        #expect(WinchEntryPoint.run(arguments: [command]) { _ in false } == error)
        for args in [["-desktop", "bad"], ["-regex", "["]] {
            #expect(
                WinchEntryPoint.run(arguments: [command] + args) { _ in
                    Issue.record("Unexpected permission request")
                    return false
                } == error)
        }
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
    #expect(try pipeline(["undo"], "1").smoothMilliseconds == 0)
    #expect(try pipeline(["undo", "-smooth", "0"], "1").smoothMilliseconds == 0)
    for args in [
        ["move", "center"], ["move", "edge", "left"], ["move", "display", "right"], ["move", "up", "-step", "40", "-force"],
        ["summon"], ["snap", "fill"], ["grow", "horizontal", "-anchor", "right"], ["shrink", "vertical"], ["undo"],
    ] {
        let input = try pipeline(args + ["-smooth"], "12\n7")
        #expect(input.smoothMilliseconds == 100 && input.ids == [12, 7])
    }
    let input = try pipeline(["snap", "left", "-cycle", "-smooth", "500", "-gap", "8"], "2\n3")
    #expect(input.smoothMilliseconds == 500)
    #expect(input.ids == [2, 3])
    let explicit = try pipeline(["undo", "-smooth", "-id", "7"], "bad")
    #expect(explicit.smoothMilliseconds == 100)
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

@Test func windowActionsRespectSelectorsAndPipes() throws {
    for action in WindowAction.allCases {
        let name = action.rawValue
        #expect(WindowCommand(arguments: [name]) == .manage(action))
        #expect(WindowCommand(arguments: [name, "extra"]) == nil)
        #expect(CommandHelp(rawValue: name)?.text.contains("-focused") == true)
    }
    #expect(try pipeline(["close"], "7\n3\n7\n").ids == [7, 3])
    #expect(try pipeline(["close", "-id", "4"], "bad").ids == [4])
    #expect(try pipeline(["close", "-focused"], "bad").ids == nil)
    #expect(try pipeline(["close"], "").ids == [])
    #expect(throws: WinchError.self) { try pipeline(["close", "-smooth"], "") }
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

@Test func aliasEditorConfirmsTheCurrentOwnerAndRemovesOnlyItsOwnName() throws {
    let target = WindowIdentity(pid: 1, id: 2, launchedAt: .distantPast)
    let other = WindowIdentity(pid: 1, id: 3, launchedAt: .distantPast)
    let replacement = WindowIdentity(pid: 1, id: 3, launchedAt: .distantFuture)
    var edit = AliasEdit(target: target)
    var aliases = ["docs": other]
    #expect(throws: WinchError.self) { try edit.assign("-invalid", in: &aliases) }
    #expect(try !edit.assign("docs", in: &aliases))
    #expect(aliases == ["docs": other])
    aliases["docs"] = replacement
    #expect(try !edit.assign("docs", in: &aliases))
    #expect(throws: WinchError.self) { try edit.remove("docs", in: &aliases) }
    #expect(aliases == ["docs": replacement])
    #expect(try edit.assign("docs", in: &aliases))
    #expect(try edit.assign("guide", in: &aliases))
    try edit.remove("guide", in: &aliases)
    #expect(aliases == ["docs": target])
}

@Test func aliasChipsRequireTwoDeliberatePressesAndNavigateInDisplayOrder() {
    var chips = AliasChips(names: ["docs", "mail", "work"])
    #expect(chips.backspace(repeating: true) == nil && chips.selected == nil)
    #expect(chips.backspace(repeating: false) == nil && chips.selected == "work")
    #expect(chips.backspace(repeating: true) == nil)
    chips.move(-1)
    #expect(chips.backspace(repeating: false) == "mail")
    chips.move(1)
    #expect(chips.selected == "work")
}

@Test(arguments: [Direction.left, .right, .up, .down])
func swapUsesDirectionalFocusAndExchangesUnequalFrames(_ direction: Direction) throws {
    let input = try pipeline(["swap", direction.rawValue, "-smooth", "120"], "bad")
    guard case .command(.swap(.direction(let parsed))) = input.action else {
        Issue.record("Expected swap")
        return
    }
    #expect(input.usesFocus && input.smoothMilliseconds == 120)
    let start = CGRect(x: 500, y: 500, width: 300, height: 250)
    let target = CGRect(
        x: direction == .left ? 0 : direction == .right ? 850 : 500,
        y: direction == .up ? 0 : direction == .down ? 850 : 500, width: 400, height: 350)
    let windows = [Window(pid: 1, frame: start, id: 1), Window(pid: 2, frame: target, id: 2)]
    let plan = focusPlan(in: windows, from: start, toward: parsed, focusedWindowID: 1)
    let neighbor = try #require(plan.candidates.first)
    let a = SwapFrame(from: start, to: neighbor.frame)
    let b = SwapFrame(from: neighbor.frame, to: start, resizable: false)
    #expect(a.target == target)
    #expect(b.target == CGRect(origin: start.origin, size: target.size))
    #expect(a.accepts(CGRect(origin: target.origin, size: start.size)))
    #expect(!a.accepts(CGRect(origin: start.origin, size: target.size)))
}

@Test func swapRejectsSelectorsAndInvalidDirections() {
    for args in [["swap"], ["swap", "last", "left"], ["swap", "left", "-id", "7"], ["swap", "up", "-alias", "a"], ["undo", "left"]] {
        #expect(throws: WinchError.self) { try pipeline(args, "") }
    }
}

@Test func swapLastUsesVisibleFocusHistory() throws {
    let input = try pipeline(["swap", "last", "-smooth"], "bad")
    guard case .command(.swap(.last)) = input.action else {
        Issue.record("Expected swap last")
        return
    }
    #expect(input.usesFocus && input.smoothMilliseconds == 100)

    let ids = (1...5).map { WindowIdentity(pid: 1, id: UInt32($0), launchedAt: .distantPast) }
    var history = WindowHistory()
    for id in ids { history.recordFocus(from: nil, to: id) }
    let windows = [1, 2, 5].map { Window(pid: 1, frame: .zero, id: UInt32($0)) }
    #expect(history.previousWindows(from: ids[4], visible: windows) == [ids[1], ids[0]])
}

@Test func swapRechecksVisibilityAfterCandidateSelection() {
    let candidate = WindowIdentity(pid: 1, id: 2, launchedAt: .distantPast)
    let visible = Window(pid: 1, frame: .zero, id: 2)
    #expect(candidate.isVisible(in: [visible]))
    #expect(!candidate.isVisible(in: []))
    #expect(!candidate.isVisible(in: [Window(pid: 3, frame: .zero, id: 2)]))
}
