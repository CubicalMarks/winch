import Testing

@testable import Winch
@testable import WinchCLI

@Test(arguments: [Direction.left, .right, .up, .down])
func parsesFocusWithADirection(_ direction: Direction) {
    #expect(WindowCommand(arguments: ["focus", direction.rawValue]) == .focus(.direction(direction)))
    #expect(WindowCommand(arguments: [direction.rawValue]) == nil)
}

@Test(arguments: [["focus"], ["focus", "diagonal"], ["focus", "left", "-step", "10"]])
func rejectsInvalidFocusArguments(_ arguments: [String]) {
    #expect(WindowCommand(arguments: arguments) == nil)
}

@Test @MainActor func onlyValidWindowAndDesktopCommandsPromptForAccessibility() {
    var prompts: [Bool] = []
    func run(_ arguments: [String]) -> Int32 {
        WinchEntryPoint.run(arguments: arguments) { prompt in
            prompts.append(prompt)
            return false
        }
    }
    #expect(run(["-version"]) == 0)
    #expect(run(["--version"]) != 0)
    #expect(run(["-help"]) == 0)
    #expect(run([]) != 0)
    #expect(run(["desktop", "bad"]) != 0)
    #expect(run(["desktop", "left"]) != 0)
    #expect(run(["desktop", "right"]) != 0)
    #expect(run(["desktop", "last", "2"]) != 0)
    #expect(run(["move", "desktop", "last"]) != 0)
    #expect(prompts.isEmpty)
    #expect(run(["-check-accessibility"]) == 1)
    #expect(run(["focus", "right"]) != 0)
    #expect(run(["desktop", "prev"]) != 0)
    #expect(run(["desktop", "next"]) != 0)
    #expect(run(["desktop", "last"]) != 0)
    #expect(prompts == [false, true, true, true, true])
    #expect(WinchEntryPoint.run(arguments: ["-check-accessibility"]) { _ in true } == 0)
}

@Test @MainActor func commandHelpDoesNotRequestAccessOrReadTargets() {
    for flag in ["-help", "--help", "-h"] {
        #expect(
            WinchEntryPoint.run(arguments: ["find", flag]) { _ in
                Issue.record("Unexpected permission request")
                return false
            } == 0)
    }
    #expect(CommandHelp.find.text.contains("-title TEXT"))
    #expect(!CommandHelp.find.text.contains("winch desktop"))
    #expect(CommandHelp.usageError("find").contains("winch find -help"))
}

@Test func helpFitsAnEightyColumnTerminal() {
    for text in [CommandHelp.overview] + CommandHelp.allCases.map(\.text) {
        let bannerLines = text == CommandHelp.overview ? 1 : 0
        #expect(text.split(separator: "\n", omittingEmptySubsequences: false).count + bannerLines <= 22)
        for line in text.split(separator: "\n") {
            #expect(line.count <= 76)
        }
    }
}
