import Winch

enum CommandHelp: String, CaseIterable {
    case list, find, focused, inspect, focus, desktop, move, summon, snap, increase, decrease, undo, zen

    static let overview = """
        Usage: winch COMMAND [OPTIONS] | -help | -version | -check-accessibility

        Find and focus
          list        Show window IDs, apps and titles
          find        Print matching IDs for a pipeline
          focused     Print the focused window ID
          inspect     Show window details
          focus       Select a window by direction, history or ID
          desktop     Switch Spaces on the pointer’s display

        Arrange
          move        Move by points, to an edge, display or desktop
          summon      Center under the pointer
          snap        Fit a window to part or all of a display
          increase    Grow horizontally or vertically
          decrease    Shrink horizontally or vertically
          zen         Hide other windows or restore them
          undo        Restore the last change to each window

        Try   winch find -app Safari | winch snap left
        Help  winch COMMAND -help   ·   man winch
        """

    static func usageError(_ command: String?) -> String {
        guard let command, let topic = Self(rawValue: command) else {
            return "Usage: winch COMMAND [OPTIONS]\nRun winch -help for the command list."
        }
        return "Usage: \(topic.synopsis)\nRun winch \(command) -help for examples."
    }

    var synopsis: String {
        switch self {
        case .list: "winch list [-json] [FILTERS]"
        case .find: "winch find [FILTERS]"
        case .focused: "winch focused"
        case .inspect: "winch inspect [-json] [-id ID | -focused]"
        case .focus: "\(FocusCommand.usage)\n       winch focus -id ID\n       winch find [FILTERS] | winch focus"
        case .desktop: DesktopCommand.usage
        case .move: MoveCommand.usage
        case .summon: "winch summon [-smooth [MS]]"
        case .snap: SnapCommand.usage
        case .increase, .decrease: "winch \(rawValue) horizontal|vertical [-step POINTS]\n       [-anchor ANCHOR] [-smooth [MS]]"
        case .undo: UndoCommand.usage
        case .zen: "winch zen"
        }
    }

    private static let filters = """
        Filters (all must match)
          -app NAME     Full app name, ignoring case
          -title TEXT   Part of the title, ignoring case
          -bundle ID    Exact bundle identifier
          -pid PID      Process ID
          -display N    Display number, starting at 1
          -desktop N    Space number on each display, including inactive Spaces
          -desktop all  Search all Spaces across displays
          -visible      On screen, even if covered
          -hidden       App is hidden
          -minimized    Window is minimized
        """

    private static let targets = """
        Targets default to focus. Pipe one ID per line to select windows.
        Use -id ID or -focused to override stdin. An empty pipe does nothing.
        """

    private static let arrangement = """
        -smooth [MS] animates for \(WindowMotion.defaultMilliseconds) ms by default. Choose 0 to 500 ms.
        Reduce Motion and held-key repeats in winch-hotkey skip animation.

        \(targets)
        """

    var text: String {
        let details: String
        switch self {
        case .find:
            details = """
                Print one ID per line. Exit 0 for matches, 1 for none, 2 on error.

                \(Self.filters)

                Examples
                  winch find -app Safari -title GitHub
                  winch find -app Safari -visible | winch snap left
                """
        case .list:
            details = """
                Print tab-separated ID, app and title. Use -json for a JSON array.

                \(Self.filters)

                Examples
                  winch list -visible
                  winch list -json | jq '.[].frame'
                """
        case .focused:
            details = "Print the focused window ID.\n\nExample\n  winch focused | winch inspect"
        case .inspect:
            details = """
                Show identity, frame and window state. With -json, one requested ID
                gives an object and zero or multiple IDs give an array.

                \(Self.targets)

                Example
                  winch find -app Terminal | winch inspect -json
                """
        case .focus:
            details = """
                Focus a neighbour or a window by ID.
                Visit shared windows before moving on to the next stack.
                last returns to the most recent available window in Winch history.
                It can switch Spaces, unhide apps and restore minimized windows.
                Closed windows drop out of history. Repeat to switch back.
                Direct focus takes exactly one distinct ID.

                Example
                  winch find -app Safari | head -1 | winch focus
                """
        case .desktop:
            details = """
                Switch Spaces on the pointer’s display. Numbers start at 1.
                At either end, prev and next stop silently. Repeat last to toggle.

                Example
                  winch desktop last
                """
        case .move:
            details = """
                Move by 10 points by default. Use -force to go beyond the usable edge.
                Move desktop follows focus unless given IDs and does not take -smooth.

                \(Self.arrangement)

                Examples
                  winch move right -step 40 -smooth
                  winch find -app Terminal | winch move desktop 3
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
                  -cycle        Cycle size on sides or center.
                  -gap POINTS   Leave space between tiles in whole points.

                \(Self.arrangement)

                Example
                  winch snap left -cycle thirds -gap 12 -smooth 100
                """
        case .increase, .decrease:
            details = """
                Change width or height by 10 points by default.

                Anchors
                  topLeft       top       topRight
                  left          center    right
                  bottomLeft    bottom    bottomRight

                \(Self.arrangement)

                Example
                  winch \(rawValue) horizontal -step 40 -anchor left
                """
        case .undo:
            details = """
                Restore the last move, resize, snap or summon for each window.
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
