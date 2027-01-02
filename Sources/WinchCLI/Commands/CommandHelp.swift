import Winch
import WinchAliases

enum CommandHelp: String, CaseIterable {
    case geometry, displays, desktops, list, find, focused, inspect, focus, swap, desktop, move, summon, snap, grow, shrink, undo, zen

    case alias, unalias, id
    case close, minimize, restore, raise, fullscreen, hide, unhide, quit

    static let overview = """
        Usage: winch COMMAND [OPTIONS] | -help | -version | -check-accessibility

        Find and focus
          list        Show window IDs, apps and titles
          find        Print matching IDs for a pipeline
          id          Print the ID of the focused window or a named window
          focused     Synonym for id without a name
          inspect     Show window details
          focus       Select a window by direction, history, ID or alias
          alias       Name a window or list aliases
          unalias     Forget a window name
          displays    List display geometry and active Spaces
          desktops    List all Spaces in Mission Control order
          desktop     Switch Spaces on a display

        Windows
          close       Request a normal window close
          minimize    Send a window to the Dock
          restore     Bring a minimized window back
          raise       Bring a window to the front
          fullscreen  Toggle native macOS full screen

        Applications
          hide        Hide an app across all Spaces
          unhide      Show a hidden app
          quit        Request a normal app quit

        Arrange
          geometry    Read or set a window frame
          move        Move by points, to an edge, display or desktop
          swap        Swap places by direction or focus history
          summon      Center under the pointer
          snap        Fit a window to part or all of a display
          grow        Make a window wider or taller
          shrink      Make a window narrower or shorter
          zen         Hide other windows or restore them
          undo        Restore the last change to each window

        Try   winch find -app Safari | winch snap left
        Help  winch COMMAND -help   ·   man winch
        """

    init?(command: String) {
        self.init(rawValue: ResizeCommand.canonicalName(command))
    }

    static func usageError(_ command: String?) -> String {
        guard let command, let topic = Self(command: command) else {
            return "Usage: winch COMMAND [OPTIONS]\nRun winch -help for the command list."
        }
        return "Usage: \(topic.synopsis)\nRun winch \(topic.rawValue) -help for examples."
    }

    var synopsis: String {
        switch self {
        case .geometry:
            """
            winch geometry [-x X | -right R] [-y Y | -bottom B] [-w W] [-h H]
                   [-force] [-smooth [MS]] [-print | -header | -json]
                   [-id ID | -alias NAME | -focused]
            """
        case .displays: "winch displays [-header | -json]"
        case .desktops: "winch desktops [-display N] [-header | -json]"
        case .list: "winch list [-json] [FILTERS] [TEXT]"
        case .find: "winch find [FILTERS] [TEXT]"
        case .focused: "winch focused"
        case .alias: "winch alias [-prompt | NAME [-id ID | -alias NAME | -focused]]"
        case .unalias: "winch unalias NAME"
        case .id: "winch id [NAME]"
        case .inspect: "winch inspect [-json] [-id ID | -alias NAME | -focused]"
        case .focus: "\(FocusCommand.usage)\n       winch focus -id ID | -alias NAME\n       winch find [FILTERS] [TEXT] | winch focus"
        case .desktop: DesktopCommand.usage
        case .move: MoveCommand.usage
        case .summon: "winch summon [-smooth [MS]]"
        case .snap: SnapCommand.usage
        case .grow, .shrink: "winch \(rawValue) horizontal|vertical [-step POINTS]\n       [-anchor ANCHOR] [-smooth [MS]]"
        case .undo: "winch undo [-smooth [MS]]"
        case .swap: "winch swap left|right|up|down|last [-smooth [MS]]"
        case .close, .minimize, .restore, .raise, .fullscreen, .hide, .unhide, .quit:
            "winch \(rawValue) [-id ID | -alias NAME | -focused]"
        case .zen: "winch zen"
        }
    }

    private static let filters = """
        Filters (all must match)
          TEXT          App name or title
          -app TEXT     App name
          -title TEXT   Window title
          -bundle ID    Exact bundle identifier
          -pid PID      Process ID
          -display N    Display number, starting at 1
          -desktop N    Space number on each display, including inactive Spaces
          -desktop all  Search all Spaces across displays
          -visible      On screen, even if covered
          -hidden       App is hidden
          -minimized    Window is minimized

        Text matches substrings. All modes ignore case. Optional, for all text:
          -exact        Whole field
          -regex        Regular expression anywhere in the field
          -fuzzy        Characters in order, best matches first
        """

    private static let targets = """
        Targets default to focus. Pipe one ID per line to select windows.
        Use -id ID, -alias NAME or -focused to override stdin.
        An empty pipe does nothing.
        """

    private static let animation = """
        -smooth [MS] animates for \(WindowMotion.defaultMilliseconds) ms by default. Choose 0 to 500 ms.
        Reduce Motion and held-key repeats in winch-hotkey skip animation.
        """

    private static let arrangement = "\(animation)\n\n\(targets)"

    var text: String {
        func action(_ description: String, filter: String = "-app Safari") -> String {
            """
            \(description)

            \(Self.targets)

            Example
              winch find \(filter) | head -1 | winch \(rawValue)
            """
        }

        let details: String
        switch self {
        case .close: details = action("Request a normal close. The app may prompt to save changes.")
        case .minimize: details = action("Minimize each window to the Dock.")
        case .restore: details = action("Restore minimized windows. Use unhide to show a hidden app.", filter: "-minimized")
        case .raise: details = action("Raise each window without requesting keyboard focus.")
        case .fullscreen: details = action("Toggle native macOS full screen for each window.")
        case .hide: details = action("Hide each selected window’s app once, across all Spaces.")
        case .unhide: details = action("Show each hidden app once. Minimized windows stay minimized.", filter: "-hidden")
        case .quit: details = action("Ask each app to quit once. The app may prompt to save changes.")
        case .geometry:
            details = """
                Tab-separated id x y w h display, relative to the usable top left.
                Supply points or percentages of usable width or height to set a frame.
                -h requires a height. Use -help or --help for geometry help.
                Measure -right and -bottom inward. Use -force to allow overhang.
                For the actual frame, choose one of -print, -header or -json.
                JSON follows inspect. One target gives an object on success and no
                output on failure. Zero or multiple targets give an array of successes.

                \(Self.arrangement)

                Example
                  winch geometry -x 50% -y 0 -w 50% -h 100% -header
                """
        case .displays:
            details = """
                Tab-separated display x y w h main pointer focused desktop.
                Usable bounds in global points. Flags are 1 or 0, unknowns are -.
                JSON adds full bounds and native IDs in an array.

                Example
                  winch displays -header
                """
        case .desktops:
            details = """
                Tab-separated display desktop id active type, or a JSON array.
                Shared Spaces appear once with display shared (null in JSON).
                Active is 1 or 0. Numbers start at 1 and can change.

                Example
                  winch desktops -display 1 -json
                """
        case .find:
            details = """
                Print one ID per line. Exit 0 for matches, 1 for none, 2 on error.

                \(Self.filters)

                Examples
                  winch find github
                  winch find -regex -app '^Safari$' -title GitHub
                  winch find -exact -app Safari
                  winch find -app Safari -visible | winch snap left
                """
        case .list:
            details = """
                Print tab-separated ID, app and title. Use -json for a JSON array.

                \(Self.filters)

                Examples
                  winch list -visible -fuzzy vsc
                  winch list -json | jq '.[].frame'
                """
        case .id, .focused:
            details = """
                winch id and winch focused print the focused window ID.
                winch id NAME prints the ID for a window alias.
                Both commands ignore standard input.

                Example
                  winch id | winch inspect
                  winch id editor
                """
        case .alias, .unalias:
            details = """
                winch alias -prompt edits aliases for the focused window.
                Return assigns a name or closes the editor if the field is empty.
                Click × to remove an alias.
                With an empty field, Backspace selects the last alias.
                Left and Right navigate. Backspace removes the selected alias.
                Escape clears the selection or closes the editor.
                Press Return again to confirm reassignment.
                winch alias NAME saves the focused window or one piped ID.
                \(AliasName.guidance)
                Reuse a name to replace it. Aliases last for this login session.

                winch alias lists names, IDs, apps and titles as tab-separated rows.
                winch id NAME prints one ID. winch unalias NAME forgets it.
                Use -alias NAME wherever you can select a window by ID.

                Example
                  winch alias editor
                  winch focus -alias editor
                  winch id editor | winch inspect
                """
        case .inspect:
            details = """
                Show identity, frame and window state. With -json, one requested ID
                gives an object on success and no output on failure. Zero or multiple
                distinct IDs give an array of successful results in input order.

                \(Self.targets)

                Example
                  winch find -app Terminal | winch inspect -json
                """
        case .focus:
            details = """
                Focus a neighbour or a window by ID or alias.
                Prefer the same row or column and the frontmost neighbour
                just beyond the focused edge. Keep pressing to cycle a stack.
                At a dead end, cycle through covered windows in a stable order.
                last returns to the most recent available window in Winch history.
                It skips minimized windows and hidden apps.
                Use last -visible to stay on the active Spaces across all displays.
                Closed windows drop out of history. Repeat to switch back.
                Without focus, directions and last (after exhausting history)
                pick the frontmost window, preferring the pointer’s display.

                Direct focus takes one distinct ID and can restore a minimized
                window or unhide its app.

                Example
                  winch find -app Safari | head -1 | winch focus
                """
        case .desktop:
            details = """
                Switch on display N or the pointer’s display. Numbers start at 1.
                At either end, prev and next stop silently. Repeat last to toggle.

                Example
                  winch desktop last -display 1
                """
        case .move:
            details = """
                Move by 10 points by default. Use -force to go beyond the usable edge.
                Move desktop follows the focused window and does not take -smooth.
                On macOS 27.3+, keep Control–Arrow enabled for stepwise moves.
                Winch can briefly enable default Switch to Desktop N shortcuts.
                On earlier versions, use -id, -alias or piped IDs to move
                windows without following them.

                \(Self.arrangement)

                Examples
                  winch move display 2 -smooth
                  winch move desktop next
                """
        case .summon:
            details = "Center windows under the pointer.\n\n\(Self.arrangement)\n\nExample\n  winch list | fzf | cut -f1 | winch summon"
        case .snap:
            details = """
                Positions
                  left, center, right, up, down, fill
                  topLeft, topRight, bottomLeft, bottomRight

                Options
                  -fill         Use the full width for up or down.
                  -cycle        Cycle sides or center through ½, ⅔, ¾, ¼, ⅓.
                                Moving or resizing resets the cycle.
                  -smart        Match the last opposite snap if its window is still open.
                                A newer split changes the cycle only if the size changes.
                                No timeout. Each Space and display keeps its own splits.
                  -gap POINTS   Leave space between tiles in whole points.

                \(Self.arrangement)

                Example
                  winch snap left -smart -cycle thirds -gap 12 -smooth 100
                """
        case .grow, .shrink:
            details = """
                Change width or height by 10 points by default.
                The anchor stays fixed while there is room. At a screen edge,
                growth continues on the opposite side.

                Anchors
                  topLeft       top       topRight
                  left          center    right
                  bottomLeft    bottom    bottomRight

                \(Self.arrangement)

                Example
                  winch \(rawValue) horizontal -step 40 -anchor left
                """
        case .swap:
            details = """
                Swap positions and sizes using the same order as directional focus.
                Use last for the most recent other window still on screen.
                Skip hidden and minimized windows without switching Spaces.
                Keep keyboard focus. Apps may constrain the size.
                Uses the focused window only and ignores stdin.

                \(Self.animation)

                Example
                  winch swap right -smooth
                """
        case .undo:
            details = """
                Restore the previous frame for each window. Undo a swap from
                either window to restore both if neither has changed since.
                Repeat to step back through its history.

                \(Self.arrangement)

                Example
                  winch find -app Terminal | winch undo
                """
        case .zen:
            details = """
                Keep the focused window and hide the others on its Space.
                If none has focus, pick the frontmost window, preferring the
                display under the pointer.
                Hiding an app affects all its Spaces. Run again to restore.

                Example
                  winch zen
                """
        }
        return "Usage: \(synopsis)\n\n\(details)"
    }
}
