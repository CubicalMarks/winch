<p align="center">
  <img src="docs/assets/winch-terminal-hauler.png" width="640" alt="A pixel-art winch hauls a tilted green terminal window into alignment">
</p>

<h1 align="center">winch</h1>

<p align="center">Focus, move, resize, and snap macOS windows from the command line. Jump instantly between desktops and pick windows across Spaces with a keyboard-driven visual picker.</p>

<p align="center">
  <a href="https://winch.terminal.se/">Website</a> ·
  <a href="https://winch.terminal.se/docs.html">Documentation</a> ·
  <a href="https://terminal.se/on-window-management/">Why I built Winch</a> ·
  <a href="https://github.com/CubicalMarks/winch/releases/latest">Download</a>
</p>

## Philosophy

**Your desktop is yours to arrange.** Winch leaves your windows where you put them, even as you open and close others.

Winch is deliberately non-tiling. Move, resize or snap windows whenever you like, or let them overlap.

You can hide the menu bar icon and keep using every shortcut. The switcher appears when you call it and disappears when you’re done.

In the Unix tradition, Winch’s small tools work together. Run a command, pipe its output into another or bind it to a key.

Shortcuts are shell commands in a plain text file. Use the built-in listener, bring your own or skip shortcuts entirely. The window commands work without a background service.

## Install

Winch requires **Apple Silicon and macOS 26 or later**.

[Download Winch for Mac](https://github.com/CubicalMarks/winch/releases/latest/download/winch-macos-arm64.dmg), open the disk image and drag **Winch.app** into **Applications**. Open the installed app to start setup in Terminal.

- Optionally link `winch`, `winch-switch`, `winch-hotkey` and `winch-manage` into `~/.local/bin`. Setup appends it to your zsh or bash PATH only if you answer **y**. Open a new terminal to use the commands.
- [Keyboard shortcuts](docs/winch-hotkey.md) work without links. If you have no config, setup offers starter bindings. **Command–Tab** replaces the macOS app switcher with a window picker. **Fn–Control–Arrows** resize windows and override macOS tiling.
- Choose whether to start shortcuts now and at login. Give Winch [window control](#window-control) and, if requested, Input Monitoring. Return to Terminal and press **Return** to restart and verify shortcuts. Enter **n** to finish without granting access. The switcher requests Screen Recording on first use of thumbnails.

After initial setup from Finder, Terminal stays open. Try `winch snap left` and `winch undo` or close the window. Commands work in that session even without permanent links.

### Manage Winch

Open **Winch.app** or run `winch-manage` in an interactive terminal to edit or reload shortcuts, check permissions, manage startup, repeat setup or uninstall.

Starting shortcuts during first setup shows the [menu bar hook](docs/winch-hotkey.md#menu-bar). Use option **4** to show or hide it. Use the hook to pause shortcuts, track window focus, open the editor, check for updates or quit the listener for this session.

**Edit shortcuts** (`winch-hotkey -edit`) lets you record shortcuts, configure actions such as **Swap**, **Edit aliases** and **Focus alias**, or enter shell commands. Reopening a config brings its editor forward. **Edit shortcuts in text editor** (`winch-hotkey -edit-cli`) opens the [same file](docs/winch-hotkey.md#edit-shortcuts) in `$EDITOR`. Both accept `-config PATH`.

Click the version at the top of the hook menu to open **About Winch**. **Check for Updates…** opens the same window and checks GitHub’s latest stable release. You can read the release notes and install a newer version. Checks run only on request, including in development builds. `winch-manage` keeps updates in Terminal.

Winch verifies the archive checksum and Developer ID signatures, replaces the app in place and restarts the listener if loaded. If setup fails, it restores the previous app. You can also replace Winch.app from the disk image and reopen it.

**Uninstall** keeps your shortcut config and shell profile and reveals Winch.app in Finder. Move the selected app to the Trash to finish.

### Install or update in Terminal

This installs Winch in `~/Applications` and runs setup in Terminal. For `/Applications`, use **Check for updates** or the disk image.

```sh
curl -fsSL https://github.com/CubicalMarks/winch/releases/latest/download/install.sh | sh
```

Updates keep your settings, validate bindings and restart the loaded login agent. Replace `| sh` with `| sh -s -- --setup` to repeat setup or `| sh -s -- --no-setup` to install the app and command links without prompts. Fresh noninteractive installs also skip prompts.

<details>
<summary>Build from source</summary>
<div>

Use Swift 6.2 or later and the macOS 26 SDK from Xcode 26 or its Command Line Tools.

```sh
git clone https://github.com/CubicalMarks/winch.git
cd winch
make install
```

This installs the three standalone tools in `~/.local/bin`. The `winch-manage` menu comes with Winch.app. See the [developer guide](https://github.com/CubicalMarks/winch/blob/main/developer/building.md) for custom paths, signing and tests.

</div>
</details>

For manual zsh setup, add this line to `~/.zshrc` (create the file if needed) and open a new terminal.

```sh
export PATH="$PATH:$HOME/.local/bin"
```

### Zsh completion

Setup offers Tab completion for `winch`, `winch-hotkey` and `winch-switch` when you link the commands. It leaves symlinked profiles alone.

For manual setup or `make install`, add these lines to `~/.zshrc`. If your shell already runs `compinit`, add only the first line before it.

```zsh
fpath+=("$HOME/.local/share/zsh/site-functions")
autoload -Uz compinit
compinit
```

Open a new terminal and press **Tab** after `winch snap `, `winch focus ` or `winch swap `. Try `winch-hotkey -menu ` or `winch-switch -style=` for option values. With [window control](#window-control), zsh also suggests window names after `-alias`, `winch id` and `winch unalias`.

### Window control

In **System Settings → Privacy & Security**, enable **Winch** for shortcuts. For commands run directly, enable your terminal or shortcut runner separately.

- **macOS 26** — Accessibility
- **macOS 27.0–27.2** — Device Control and Data Access
- **macOS 27.3 and later** — System & App Protection Override

If Winch is missing, click **+** and select the installed **Winch.app**.

Winch listens for shortcuts, runs your configured commands locally and manages windows. On macOS 27.3 and later, the [full override dialog](https://support.apple.com/en-us/149699) lists everything that access permits, including reading private data and controlling other apps. Review each item before deciding.

For a quieter menu bar, turn off **Live Updates** in the Winch indicator. This leaves permissions unchanged.

## Use

Use a single dash for options. If you’re upgrading, change double-dash options in scripts and shortcuts, for example `--hold=cmd` to `-hold=cmd`. The exceptions are `--help` and `--version`.

Check versions with `winch -version`, `winch-switch -version` or `winch-hotkey -version`. Help and version checks work without macOS permissions. `-help` also shows the version. [Changelog](https://github.com/CubicalMarks/winch/blob/main/CHANGELOG.md)

Try `winch -help` for an overview or `winch find -help` for options and examples. After linking commands or running `make install`, use `man winch` for the manual. From a checkout, use `man ./docs/winch.1`.

`winch -check-accessibility` checks access silently and exits with status 0 if granted or 1 otherwise.

For shortcuts managed by Winch, use `winch` with the arguments below. Move and resize default to `-step 10` in whole screen points. A window belongs to the display containing most of its area.

### Find and target windows

`winch list` shows window IDs, apps and titles. `winch find` prints one ID per line. Check the matches first, then pipe them into another command.

```sh
winch list
winch find -app Safari -title GitHub
winch find -app Safari -title GitHub | winch snap left
winch find -app Terminal -visible | winch move right
winch id | winch inspect
```

`winch id` and `winch focused` print the focused window’s ID and ignore stdin. Save the ID to keep targeting that window after focus changes.

```sh
id=$(winch id)
winch snap right -id "$id"
winch undo -id "$id"
winch focus -id "$id"
```

IDs are temporary. Winch checks the owner, app launch time and ID during a batch. Once a window closes, macOS can reuse its ID for a different owner.

**Filters**

Combine filters on `list` or `find` to require every condition.

| Filter | Match |
| --- | --- |
| `-app NAME` | Full app name, ignoring case |
| `-title TEXT` | Part of the window title, ignoring case |
| `-bundle ID`, `-pid PID` | Exact bundle identifier or process ID |
| `-display N` | Display containing most of the window, numbered from 1 in the active display list |
| `-desktop N` | Space number on its display, including inactive Spaces. Combine with `-display` to narrow it down |
| `-desktop all` | Search active and inactive Spaces across displays |
| `-visible` | On screen, even if covered |
| `-hidden`, `-minimized` | App hidden or window minimized, respectively |

If macOS Space information is unavailable, queries with `-desktop` fail.

Winch searches active Spaces across displays, including hidden and minimized windows reported by regular apps. Results start with the focused window, then on-screen windows front to back, then the rest by ID. Slow apps may give incomplete results. On inactive Spaces, macOS may withhold titles or Accessibility controls. If needed, `focus` the window before changing its geometry.

**Pipelines**

Pipe IDs into `inspect`, `geometry`, `move`, `summon`, `grow`, `shrink`, `snap`, `undo` or any of the window and app actions below. Direct `focus` requires exactly one distinct ID and can restore a minimized or hidden window. Directional focus, `focus last`, `swap`, `zen` and desktop navigation ignore stdin. On macOS 27.3 and later, `move desktop` only works on the focused window.

Winch reads pipes and stream sockets to EOF before acting. Supply one positive decimal ID per line. One malformed line rejects the batch. Duplicates run once in first-seen order. Empty pipes change nothing. Winch reports unavailable IDs on stderr and continues. Successful changes are silent.

A terminal or `/dev/null` targets the focused window. Use `-focused` to ignore an inherited pipe, or `-id ID` or `-alias NAME` to select a window. For files, use `cat ids | winch inspect`. Winch rejects direct file redirection to avoid acting on the focused window.

`find` exits 0 when windows match, 1 when none match and 2 on error. Other commands exit 0 on success and 1 on error, including partial failure. An empty `list` succeeds. An empty pipe succeeds except for direct `focus` and `alias NAME`. Shells usually report the last command’s status.

**Output for scripts**

```sh
winch list | fzf | cut -f1 | winch summon
winch list -json | jq -r '.[] | select(.frame.width > 1500) | .id' | winch snap center
winch inspect -json
```

`list` writes tab-separated rows without a header. It escapes backslashes, tabs, carriage returns and newlines as `\\`, `\t`, `\r` and `\n`. Missing titles are empty. `inspect` shows details for the focused or selected windows.

`list -json` returns an array. `inspect -json` returns an object for one distinct requested ID on success and writes nothing to stdout on failure. For zero or multiple distinct IDs it returns an array of successful results in input order, even if only one succeeds. Each record includes `id`, `pid`, `app`, `bundle`, `title`, `frame` (`x`, `y`, `width`, `height` in screen points), `display`, `desktop`, `focused`, `visible`, `hidden`, `minimized` and `fullscreen`. Unavailable fields are omitted, including `desktop` for windows on multiple Spaces.

### Name a window

Name the focused window to find it again after its title or Space changes.

```sh
winch alias editor
winch focus -alias editor
winch snap left -alias editor
winch id editor | winch inspect
winch alias
winch unalias editor
```

Bind `winch alias -prompt` to edit the focused window’s aliases. Return saves a name or closes an empty prompt. Escape cancels. If another window owns the name, press Return again to confirm reassignment.

Click **×** to remove an alias immediately. With the field empty, press **Backspace** to select the last alias, **←** or **→** to move between aliases and **Backspace** again to remove the selection. **Escape** clears the selection first, then closes the editor.

Use `-alias NAME` wherever you can use `-id ID`. Direct focus can switch Spaces, restore a minimized window or unhide its app. Other commands keep their usual behaviour.

`winch alias NAME` accepts one distinct piped ID. Zero or multiple distinct IDs return an error without changing the alias.

```sh
winch find -app Safari -title Documentation | winch alias docs
```

`winch alias` lists names, IDs, apps and titles as tab-separated rows. `winch id NAME` prints one alias’s ID. Names are case-sensitive and allow letters, numbers, dots, underscores and hyphens, except a leading hyphen.

A window can have several names. Reuse a name to reassign it. Winch checks the window ID, owner and app launch time before use. Aliases expire at logout, when the window closes or when its app relaunches.

### Read and set window geometry

```sh
winch geometry -header
winch geometry -x 50% -y 0 -w 50% -h 100%
winch geometry -right 20 -bottom 20 -w 800 -h 600 -smooth -print
winch find -app Safari | winch geometry -w 80% -json
```

Without frame options, `geometry` prints **id, x, y, w, h, display**. Coordinates start at the top left of the usable area (excluding the menu bar and Dock) on the display with the most overlap. X increases rightward, Y downward. `list` and `inspect` use global coordinates.

Combine options in one undo step. Use points or decimal percentages of usable width (`-x`, `-right`, `-w`) or height (`-y`, `-bottom`, `-h`). Winch rounds final percentage edges to whole points, so `-x 33.3% -w 16.7%` ends where `-x 50%` starts. Sizes must be positive. Use `-right` in place of `-x` or `-bottom` in place of `-y` to inset the resized window from those edges.

`-h` requires a height. Use `winch geometry -help` or `winch geometry --help` for help.

Winch fits changes within the usable area, preserving omitted values where possible. Allow overhang with `-force`, as in `-x -20 -force`. Apps and macOS may still limit the result. Changes are silent unless you request the actual frame with one of `-print` (TSV), `-header` (TSV with column names) or `-json` (JSON).

Save and restore a frame on the same display in bash or zsh:

```sh
read -r id x y w h display <<< "$(winch geometry)"
winch geometry -id "$id" -w 80%
winch geometry -id "$id" -x "$x" -y "$y" -w "$w" -h "$h"
```

### Query displays and desktops

```sh
winch displays -header
winch desktops -display 1 -json
winch desktops | awk '$4 == 1 {print $1, $2}'
```

These queries include empty destinations. Like `geometry`, they print tab-separated rows without a header. Add `-header` for column names or `-json` for structured output. Flags are 1 or 0 and unavailable values are `-`. JSON uses booleans and `null`.

| Command | Columns in order | JSON |
|---|---|---|
| `geometry` | `id x y w h display` | Same fields, with the same object, array and failure rules as `inspect -json` |
| `displays` | `display x y w h main pointer focused desktop` | Array with `display`, native `id`, full `frame`, `usable`, `main`, `pointer`, `focused`, active `desktop` and `desktopId` |
| `desktops` | `display desktop id active type` | Array with the same fields plus `shared` |

Display rows follow `-display` numbering. TSV gives usable bounds. Both JSON rectangles use `x`, `y`, `width` and `height` in global points from the main display’s top left. The flags identify the main display, the one under the pointer and the one containing the focused window. Focus can be unavailable without Accessibility access.

Desktops are ordered by display and then Mission Control position, including inactive Spaces. Types are `regular`, `fullscreen`, `other` or `unknown`. With separate Spaces disabled, each Space appears once with display `shared` (JSON `null` and `shared: true`). Filtering by any connected display includes that shared list. If Space information is unavailable, `desktops` fails and `displays` leaves active desktop fields unknown only for the affected displays.

Numbers start at 1 and can change after reordering or reconnecting displays. Use current numbers for destinations. Native Core Graphics IDs last for the display connection. Space IDs last for the life of that Space in this login session.

### Manage windows and apps

Use the focused window, pass `-id ID` or pipe IDs from `winch find`.

| Command | Action |
| --- | --- |
| `close` | Ask the app to close the window. |
| `minimize` | Send the window to the Dock. |
| `restore` | Bring a minimized window back from the Dock. |
| `raise` | Bring the window forward without requesting keyboard focus. |
| `fullscreen` | Toggle native macOS full screen. Use `snap fill` to fill the desktop instead. |
| `hide` | Hide the whole app across all Spaces. |
| `unhide` | Show the app, leaving minimized windows in the Dock. |
| `quit` | Ask the whole app to quit. |

```sh
winch fullscreen
winch find -app Safari -visible | winch minimize
winch find -app Safari -minimized | winch restore
winch find -hidden | winch unhide
```

`hide`, `unhide` and `quit` run once per app. One match can quit the entire app. Apps can prompt to save changes or cancel `close` and `quit` requests.

On another Space, `close` can work without switching desktops if macOS exposes the window’s close button.

### Focus a window

```sh
winch focus left
winch focus right
winch focus up
winch focus down
winch focus last
```

The starter shortcuts bind **Control–Command–Return** to `winch focus last`. Press it again to switch back.

`focus last` returns to the previous window, even across Spaces. First-time shortcut setup includes mouse clicks and macOS app switches in focus history. To limit history to `winch focus` and `winch-switch`, uncheck [Track Window Focus](docs/winch-hotkey.md#focus-tracking) in the hook menu or run `winch-hotkey -track-focus off`.

`focus last` skips minimized windows and hidden apps until restored or unhidden, and drops closed windows. A temporary focus failure stops the command but keeps the window in history.

If no visible window has focus, any direction selects the frontmost window on the pointer’s display, or elsewhere if that display is empty.

**Directional order**

- Winch tries windows ahead on this display, then a display in that direction, then an enclosing window extending farther or another window in the current stack.
- Left and right prefer the same row. Up and down prefer the same column. Windows align when they share at least half the shorter height or width.
- Among aligned windows crossing a line 16 points beyond the focused edge, the frontmost window determines whether to stay nearby or move to another region. Windows are nearby when they overlap the focused window by at least half the larger area. Within that region, Winch follows edge order. Repeated presses continue through nearby windows before moving on.
- Other forward windows follow edge order, aligned before diagonal. When a diagonal window overlaps a stack, Winch tries the remaining peers before it. Right compares left edges, left compares right edges, down compares top edges and up compares bottom edges.

**Overlapping windows**

- **Reachability** — When two windows compete in the same direction, Winch checks one overlapping alternative outside a stack. If no ordinary directional move on this display would select it, Winch can give it priority.
- **Stacks** form when windows overlap by at least 90% of the larger window’s area. Winch enters a stack at the frontmost window. Keep pressing in the same direction to visit the remaining peers before leaving for another region. Starting from a window already in the stack favours a directional neighbour.
- **Nested windows** have at least 99% of their area inside a larger stack member. Winch normally skips those centered behind the focused window. A center at least 10% of the focused width or height ahead can take priority over a peer. For smaller advances, the nested window must be in front of the next peer. When there’s nowhere else to go, Winch includes covered windows and repeats the same order, visiting each window once per lap. Changing direction, focusing another window or changing stack membership starts a new cycle.
- **Fallback** — If focus fails, Winch tries overlapping windows on this display that share at least half the shorter span on the perpendicular axis. Centers at least 10% of the focused width or height ahead come first. Closer centers in either direction qualify if the window extends at least 16 points past the focused edge. Finally, Winch tries the backmost overlapping window whose two edge offsets along the direction of travel total less than 16 points.

### Swap two windows

```sh
winch swap right -smooth
winch swap last
winch undo
```

Use `left`, `right`, `up` or `down` to exchange positions and sizes with the window `focus` would select. Use `last` for the most recent other window in Winch’s focus history that’s still on screen. Winch skips hidden and minimized windows without switching Spaces.

Winch raises the original window if it still has focus. Apps may limit or round the new size. Only windows that change get an undo step. With no eligible window, nothing moves.

### Clear the current Space with Zen

Run `winch zen` or press **Control–Option–Z** with the starter shortcuts to keep the focused window visible. If none has focus, Zen picks the frontmost visible window on the pointer’s display, then tries other displays. On the focused Space, Zen minimizes the app’s other windows and hides other apps with windows there. Hiding affects all Spaces. With separate Spaces, Zen uses the focused window’s display.

Run it again from any Space to restore the windows, keeping your current focus. Winch tries to restore visible windows’ stacking order, skips closed or restored items and retries unreadable windows or unconfirmed hides on the next press.

During restore, Winch briefly overlays the focused window with a snapshot to reduce flicker. This uses the same Screen Recording permission as `winch-switch` thumbnails. Zen works without it, though restores may be less smooth.

One dedicated shared-memory record per login lets each invocation exit when done.

### Pick a window visually

`winch-switch` centers the picker on the focused window’s display or, failing that, the pointer’s display. It exits when you select or cancel.

```sh
winch-switch
winch-switch -app
winch-switch -desktop=all
winch-switch -thumbnail-size 360
winch-switch -fade 180
winch-switch -no-previews
winch-switch -style=icons
winch-switch -style=list
```

**Navigate and search**

- Tab and Shift-Tab cycle, arrows move, Return or a click selects, and Escape cancels. Without `-hold`, Winch ignores repeated launches.
- Type an app name, title or alias to search in the footer. Navigate with Tab or ↑/↓. Every word must match. Exact names, titles and aliases rank first, then consecutive words in query order, then word, prefix and partial matches. Ties keep picker order.

With `-hold`, hold Command or Option and press a key below. Window and app actions need a visible selection and run once per press. During search, these keys type normally.

| Key | Action |
| --- | --- |
| **S** | Start searching. Release the modifier and type. |
| **A** | Edit aliases for the selected window without switching to it. In `-app` mode this affects only the window shown. |
| **M** | Minimize or restore the selected window. A downward chevron marks minimized windows. |
| **H** | Hide or unhide the entire app. A slashed eye marks its hidden windows. |
| **W** | Close the selected window. In `-app` mode, the app’s next window takes its place if available. |
| **Q** | Quit the selected app. Winch leaves save prompts to the app. |

After **A**, release the modifier and edit as in `winch alias -prompt`. Return saves and Escape cancels. To edit another window, select it and press **Command–A** or **Option–A** with the original modifier. You can also type to search, press Return to switch or Escape to dismiss.

**M** and **H** keep the card selected. Press again to reverse the action. Releasing the modifier leaves minimized windows and hidden apps alone. To switch elsewhere, select another card with Tab or the arrows first.

**Choose windows**

- `-desktop=current` (default) covers active Spaces on all displays. `-desktop=screen` covers only the picker display’s active Space. Both include hidden apps. Selecting a window unhides its app or restores it from the Dock as needed, then focuses it.
- `-desktop=all` uses private macOS APIs to include inactive Spaces and switch to the selected window’s Space. A circled number marks windows on a single inactive Space. You may see only the app name until macOS supplies a title or preview. **W** closes a window without switching Spaces if Winch can reach its close button. Otherwise it leaves the window alone.
- Visible windows on active Spaces come first, then visible windows elsewhere, then minimized and hidden windows. Each group sorts by focus, recency and macOS front-to-back order. `-app` keeps each app’s highest-ranked window. Login-session shared memory tracks up to 32 recent window identities.

**Appearance and permissions**

- `-style=thumbnails` is the default. `-style=icons` and `-style=list` skip capture and show a compact grid or single column. `-no-previews` shows compact labeled cards.
- `-thumbnail-size` sets maximum width in points (128–640, default 280). Previews keep their proportions. Winch balances centered rows and shortens the layout to avoid scrolling when possible.
- `-fade` takes 250 ms each way. Choose 0–500 ms, for example `-fade 180`. Focus starts on confirmation during fade-out. The panel opens and closes instantly by default, with `-fade 0` or under Reduce Motion.
- **Accessibility** — Allow [window control](#window-control), then reopen the picker.
- **Screen Recording** — `winch-switch` requests access before opening the first thumbnail picker. Grant it to the app macOS names, often your terminal or shortcut runner. If you released the modifier during the prompt, press the shortcut again. For the login agent, run `winch-hotkey -restart` after granting access. From Terminal, request access with `winch-switch -request-preview-access`. Without access, the picker shows icons and Zen restores and desktop moves skip snapshots. Neither operation prompts for access.

**Preview cache**

The picker starts with cached thumbnails or app icons. It shows the first batch together when capture finishes or after 100 ms, whichever comes first. As you scroll, Winch loads visible rows and prefetches one row above and below. Later previews appear as they’re ready.

Winch refreshes on-screen previews in the background, starting with the previously focused window. It skips captures under two seconds old. New images fade in unless Reduce Motion is on.

Winch keeps cached thumbnails for off-screen windows and tries to capture missing ones. It refreshes off-screen captures and previews of hidden or minimized windows the next time it sees those windows on-screen.

After the previously focused window, missing previews take priority over stale ones. Shared memory holds up to 64 compressed previews per login session, evicting the oldest capture first.

**Hold to switch**

The [default hotkey config](docs/winch-hotkey.md#configuration) includes both shortcuts. Command–Tab covers all desktops and Option–Tab covers active Spaces.

```text
cmd - tab         : winch-switch -desktop=all -hold=cmd
shift + cmd - tab : winch-switch -desktop=all -hold=cmd -reverse
alt - tab         : winch-switch -hold=option
shift + alt - tab : winch-switch -hold=option -reverse
```

Hold the modifier, tap Tab to cycle and release to focus. Add Shift to reverse without releasing the modifier. `-reverse` starts on the last card or steps back one card if the picker is open with the same `-hold` modifier.

To restore the macOS app switcher in both directions, comment out the Command–Tab and Shift–Command–Tab lines and reload the listener.

### Switch desktops instantly

Jump to an adjacent, numbered or last-used Space on the pointer’s display, even if it’s empty. Append `-display N` to select a display explicitly.

```sh
winch desktop prev
winch desktop next
winch desktop last
winch desktop 1
winch desktop 3 -display 2
```

`prev` and `next` switch to adjacent Spaces and succeed silently at the ends. Out-of-range numbers return an error. If macOS omits a Space ID on the selected display, Winch refuses to switch to avoid the wrong destination.

`last` returns to the Space Winch last left on the pointer’s display. Repeat to toggle between the two Spaces, even after reordering. If the previous Space is missing or deleted, nothing happens.

Winch remembers one previous Space per display for the login session. Switches through `winch desktop`, `winch move desktop`, `winch undo` and `winch-switch` update it. Native gestures and Mission Control switches don’t.

Numbers start at 1 and follow Mission Control’s left-to-right order, including full-screen Spaces. Recent-use sorting can change them. [Apple’s Spaces guide](https://support.apple.com/guide/mac-help/work-in-multiple-spaces-mh14112/mac)

Winch sends a completed swipe to the Dock for a near-instant switch, then verifies arrival. `winch-switch -desktop=all` uses the same gesture. Each command waits for the last switch before choosing its destination, so two quick presses can move two desktops.

### Smooth window changes

Changes are instant by default. `-smooth` animates geometry changes, moves, swaps, snaps, resizes, summons and undo over 80 ms. Specify 0–500 ms to adjust the duration. Zero disables animation. `move desktop` uses its own transition and rejects `-smooth`.

```sh
winch snap left -smooth
winch move center -smooth 120
winch grow horizontal -step 100 -anchor left -smooth
winch undo -smooth
```

Windows slow as they approach their destination. Each change takes one undo step. Reduce Motion keeps changes instant. Hold a `winch-hotkey` shortcut and only the first press animates. Overlapping steps never queue.

### Move the focused window

```sh
winch move left -step 10
winch move down -step 25
winch move right
winch move right -step 40 -force
winch move center
winch move edge right
winch move display left
winch move display 2
winch move desktop next
winch move desktop 3
winch summon
```

`winch undo` restores the previous desktop, position and size.

- **Direction** — Move by `-step` up to the usable display edge. `-force` lets you go farther where macOS and the app allow.
- `move center` centers the window in the usable area.
- `move edge left|right|up|down` aligns one edge and preserves the other axis.
- `move display left|right|up|down|<number>` scales the window’s position and size proportionally between usable display areas. Winch prefers a display straight ahead and does nothing if there’s no display in that direction.
- `move desktop prev|next|<number>` moves the focused window to another desktop on its display, follows it and keeps it focused. Undo follows it back. This uses private macOS Spaces APIs and requires a window on a single regular desktop.
- `prev` and `next` stop silently at the ends. Numbers use the same Mission Control order as `winch desktop`, including full-screen Spaces. Selecting a full-screen Space or an out-of-range number returns an error.
- `summon` centers the window under the pointer. macOS or the app may adjust placement near edges.

**macOS 27.3 and later** — Winch briefly holds the focused window’s title bar and sends Control–Left or Control–Right. Keep those shortcuts enabled in **Keyboard → Keyboard Shortcuts → Mission Control**. The pointer may flash. Numbered moves proceed one desktop at a time and stop if a step fails. A clear title bar and an uninterrupted path of regular desktops are required. Background moves with `-id`, `-alias` or piped IDs are unavailable.

**Earlier versions** — Desktop moves skip full-screen Spaces and can use a snapshot to reduce flicker. Explicit targets move without switching desktops. To move between displays and then desktops, use the same window ID twice. Each move has its own undo step. If the second fails, the first still applies.

```sh
id=$(winch id) &&
  winch move display 2 -id "$id" &&
  winch move desktop 3 -id "$id"
```

### Resize the focused window

```sh
winch grow horizontal -step 10
winch shrink vertical -step 20
winch grow vertical
winch grow horizontal -step 40 -anchor topLeft
winch shrink vertical -anchor bottom
```

`-step` changes the total width or height by 10 points by default. Both edges move equally unless you set `-anchor` to hold a corner, edge midpoint or the center in place. Apps may round sizes.

At a screen edge, growth continues on the opposite side until that axis fills. For example, `winch grow horizontal -step 48 -anchor left` grows right by 48 points. If only 10 fit, the remaining 38 go left.

Choose `topLeft`, `top`, `topRight`, `left`, `center`, `right`, `bottomLeft`, `bottom` or `bottomRight`.

Existing shortcuts and scripts can still use `increase` and `decrease` as aliases for `grow` and `shrink`.

### Snap the focused window

```sh
winch snap left
winch snap center
winch snap right
winch snap up
winch snap down
winch snap up -fill
winch snap down -fill -cycle -gap 12
winch snap topLeft
winch snap topRight
winch snap bottomLeft
winch snap bottomRight
winch snap fill
winch snap center -cycle thirds
winch snap right -smart -cycle -gap 12
winch snap down -cycle -gap 12
winch snap topLeft -gap 12
```

`left`, `center` and `right` use half the usable width and full height. `up` and `down` use half the height and preserve width and horizontal position. Add `-fill` for full width. Corners take a quarter. `fill` uses the entire usable area. Apps may limit size or position.

Repeat a snap with `-cycle` to change the width or height.

- `-cycle` or `-cycle all` — ½ → ⅔ → ¾ → ¼ → ⅓
- `-cycle thirds` — ½ → ⅔ → ⅓
- `-cycle fourths` — ½ → ¾ → ¼

Cycles start at ½, even for a manually sized half window. Repeating a snap advances from the window’s last recorded step, even if the app limited its size. Moving or resizing resets the cycle.

Add `-smart` to pair two windows. With the starter shortcuts, press **Control–Option–1** twice to give Codex the left two thirds. Focus Firefox and press **Control–Option–3** once to give it the remaining third.

```sh
winch snap left -smart -cycle
winch snap left -smart -cycle
# Focus the other window.
winch snap right -smart
```

Winch remembers each direction for three minutes per Space and display. After a ⅔ left snap, each new window snapped right with `-smart` starts at ⅓. Repeat with `-cycle` to advance through ½, ⅔ and so on. Right snaps leave the left split and timer unchanged.

If you change the left window from ⅔ to ¾, the next right snap adjusts its partner to ¼. Press again to cycle to ⅓. A newer snap on the opposite side only interrupts the cycle when the complementary size changes.

The same applies to up and down. Only the window taking the remaining space needs `-smart`. If the opposite snap belongs to the same window, has expired or falls outside the chosen preset, normal snapping applies.

`-gap` sets spacing in whole points (default 0). `-gap 12` leaves 12 points between tiles with matching gaps and along the left, right and bottom edges. The top stays flush. For `up` and `down`, gaps apply only vertically unless `-fill` adds side margins.

### Undo a window change

```sh
winch undo
```

Restore the focused window’s position and size before its last geometry change, move, swap, summon, resize or snap. Desktop moves return to the original Space by ID, even after renumbering. Repeat to step back through that window’s history.

Undo a swap from either window to restore both. If either frame changed, the partner is unavailable or it has a newer change, only the requested window steps back. Piping both IDs into `undo` steps each window back once.

A failed restore reports an error and clears only that window’s undo history. History stays intact if Winch can’t identify the focused window, acquire the lock or access history.

Shared memory holds the last 50 frame and desktop changes across windows and up to 32 recently focused windows without a background helper. Winch matches windows by macOS window ID, process ID and app launch time. History starts empty at login. macOS releases the memory at reboot.

## Global hotkeys

New login agents restart automatically after exit and wait for missing permissions or a corrected config at startup. Use **Manage startup** in Winch.app to stop shortcuts.

[Identify a shortcut](docs/winch-hotkey.md#identify-a-shortcut) with `winch-hotkey -watch` in the key inspector or `winch-hotkey -watch-cli` in Terminal. Both intercept shortcuts while focused and print the key code and binding. Escape exits either mode. Control–C also exits terminal mode.

Run `winch-hotkey -check` to validate the default shortcuts or `winch-hotkey -check PATH` to check another file.

Use `winch-hotkey -status` to check the login listener and `winch-hotkey -config-path` to find its shortcuts. To validate a LaunchAgent before registering it, run `winch-hotkey -check-agent PLIST`.

Use `winch-hotkey -pause` and `winch-hotkey -resume` to suspend and resume shortcuts, even without the hook.

`winch-hotkey -reload` validates bindings and waits for the listener to confirm the change. Use `winch-hotkey -restart` for a full restart. For a foreground listener, stop it with Control–C and start it again.

`winch-hotkey` takes inspiration from skhd and uses its syntax for ordinary key bindings to shell commands. [Setup guide](docs/winch-hotkey.md) · [Default shortcuts](docs/examples/hotkeys.conf)

`winch` and `winch-switch` also work with skhd and other runners that launch shell commands. [skhd compatibility and examples](docs/winch-hotkey.md#skhd-compatibility)

## License

Built by [Marcus Libäck](https://terminal.se/).

[MIT License](LICENSE)
