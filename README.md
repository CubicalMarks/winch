<p align="center">
  <img src="docs/assets/winch-terminal-hauler.png" width="640" alt="A pixel-art winch hauls a tilted green terminal window into alignment">
</p>

<h1 align="center">winch</h1>

<p align="center">Focus, move, resize, and snap macOS windows from the command line. Jump instantly between desktops and pick windows across Spaces with a keyboard-driven visual picker.</p>

## Philosophy

**Your desktop is yours to arrange.** Winch leaves your windows where you put them, even as you open and close others.

Winch is deliberately non-tiling. Move, resize and snap windows when you want to, and let them overlap when you want them to.

Winch adds nothing to your menu bar. The switcher appears when you call it and disappears when you’re done.

In the Unix tradition, Winch is a set of small tools that work together. Run a command in your terminal, pipe its output into another command or bind it to a key.

Shortcuts are shell commands in a plain text file. Use the built-in listener, bring your own or skip shortcuts entirely. The window commands work without a background service.

## Install

Winch requires **Apple Silicon and macOS 26 or later**.

[Download Winch for Mac](https://github.com/CubicalMarks/winch/releases/latest/download/winch-macos-arm64.dmg), open the disk image and drag **Winch.app** into **Applications**. Open the installed app to start setup in Terminal.

- Choose whether to link `winch`, `winch-switch`, `winch-hotkey` and `winch-manage` into `~/.local/bin`. Setup can add that directory to your zsh or bash profile. Open a new terminal to use the commands.
- [Keyboard shortcuts](docs/winch-hotkey.md) work even if you skip the links. Setup offers a starter config if you don’t have one. Its **Command–Tab** replaces the macOS app switcher with a window picker. **Fn–Control–Arrows** resize windows and override macOS tiling.
- Choose whether to start shortcuts now and at login. Allow Accessibility and, if requested, Input Monitoring. Setup waits about a minute for shortcuts to become active. Press Return to finish early. If needed, reopen Winch and choose **Reload shortcuts**. The switcher asks for Screen Recording for thumbnails on first use.

After first-time setup from Finder, Terminal stays open at a shell prompt. Try `winch snap left` and `winch undo`, or close the window. The commands work in that session even if you skipped the permanent links.

### Manage Winch

Open **Winch.app** or run `winch-manage` in an interactive terminal to use the same menu. You can edit or reload shortcuts, check permissions, manage startup, repeat setup or uninstall.

Choose **Edit shortcuts** or run `winch-hotkey -edit` to record shortcuts, configure Winch actions or enter shell commands. Opening the same config again brings its editor forward. Choose **E — Edit shortcuts in text editor** or run `winch-hotkey -edit-cli` to open the [same file](docs/winch-hotkey.md#edit-shortcuts) in `$EDITOR`. Both accept `-config PATH`.

Choose **Check for updates** to compare your version with the latest stable release on GitHub. Winch checks only when asked. You can open the release notes or choose **Update Winch** to install a newer version. Development builds get the same offer when the stable release has a higher version number.

Winch verifies the archive checksum and Developer ID signatures, replaces the app in its current folder and reloads the listener if loaded. If setup fails, Winch restores the previous app. You can also replace Winch.app using the disk image and open it again.

**Uninstall** keeps your shortcut config and shell profile and reveals Winch.app in Finder. Move the selected app to the Trash to finish.

### Install or update in Terminal

The following command installs the same app in `~/Applications` and runs setup in your terminal. For a copy in `/Applications`, use **Check for updates** or the disk image.

```sh
curl -fsSL https://github.com/CubicalMarks/winch/releases/latest/download/install.sh | sh
```

Updates preserve your settings and restart the loaded login agent after checking its bindings. To repeat setup, replace `| sh` with `| sh -s -- --setup`. Use `| sh -s -- --no-setup` to install the app and command links without questions. A fresh install without an interactive terminal also skips the questions.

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
export PATH="$HOME/.local/bin:$PATH"
```

## Use

Winch asks macOS to prompt for **Accessibility** access when a window or desktop command needs it. Enable your terminal or hotkey runner under **System Settings → Privacy & Security → Accessibility**, then repeat the command. [Apple’s guide](https://support.apple.com/guide/mac-help/allow-accessibility-apps-to-access-your-mac-mh43185/mac)

Run `winch -version`, `winch-switch -version` or `winch-hotkey -version` to check the installed version. Each tool also shows its version with `-help`. Neither option requires macOS permissions. [Changelog](https://github.com/CubicalMarks/winch/blob/main/CHANGELOG.md)

Use `winch -help` for an overview or `winch find -help` for a command’s options and examples. Run `man winch` for the full manual after linking the terminal commands or running `make install`. From a checkout, use `man ./docs/winch.1`.

`winch -check-accessibility` checks access silently and exits with status 0 if granted or 1 otherwise.

For shortcuts managed by Winch, use `winch` with the arguments below. Move and resize default to `-step 10` in whole screen points. A window belongs to the display containing most of its area.

### Find and target windows

`winch list` shows the window ID, app and title. `winch find` prints just the IDs, one per line. Try the search on its own first, then pipe it into a command to act on every match.

```sh
winch list
winch find -app Safari -title GitHub
winch find -app Safari -title GitHub | winch snap left
winch find -app Terminal -visible | winch move desktop 3
winch id | winch inspect
```

Run `winch id` (or its synonym `winch focused`) to print the focused window ID. Both ignore standard input. Save the ID to keep working with the same window after focus changes.

```sh
id=$(winch id)
winch snap right -id "$id"
winch undo -id "$id"
winch focus -id "$id"
```

IDs are temporary. Winch checks the owner, app launch time and window ID during a batch. macOS can reuse an ID after a window closes, and a bare number cannot identify its former owner.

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

By default Winch looks on active Spaces across displays, including hidden and minimized windows reported by regular apps. The focused window comes first, then on-screen windows from front to back, then remaining windows by ID. Apps that respond slowly may return incomplete results. On inactive Spaces, macOS may withhold titles or Accessibility controls. Use `focus` to switch to a window before changing its geometry if needed.

**Pipelines**

Pipe IDs into `inspect`, `geometry`, `move`, `summon`, `grow`, `shrink`, `snap`, `undo` or any of the window and app actions below. Direct `focus` requires exactly one distinct ID and can restore a minimized or hidden window. Directional focus, `focus last`, `zen` and desktop navigation ignore stdin. When given IDs, `move desktop` sends windows without following them. Ordinary desktop moves still follow the focused window.

Winch reads a pipe or stream socket to EOF before acting. Supply one positive decimal ID per line. A malformed line rejects the whole input. Duplicates run once in first-seen order. An empty pipe changes nothing. If a target is unavailable, Winch reports its ID on stderr and continues with the remaining windows. Successful changes are silent.

With a terminal or `/dev/null`, window operations default to focus. Use `-focused` to ignore an inherited pipe or select one window explicitly with `-id ID` or `-alias NAME`. For a file, use `cat ids | winch inspect`. Direct file redirection is rejected to avoid accidentally acting on the focused window.

`find` exits 0 when windows match, 1 when none match and 2 on error. Other commands exit 0 on success and 1 on error, including partial failure. An empty `list` succeeds. An empty pipe succeeds except for direct `focus` and `alias NAME`. Shells usually report the last command’s status.

**Output for scripts**

```sh
winch list | fzf | cut -f1 | winch summon
winch list -json | jq -r '.[] | select(.frame.width > 1500) | .id' | winch snap center
winch inspect -json
```

`list` writes tab-separated rows without a header. It escapes backslashes, tabs, carriage returns and newlines as `\\`, `\t`, `\r` and `\n`. Missing titles are empty. `inspect` shows details for the focused or selected windows.

`list -json` returns an array. `inspect -json` returns an object for one requested ID and an array for zero or multiple distinct IDs, in input order. Each record includes `id`, `pid`, `app`, `bundle`, `title`, `frame` (`x`, `y`, `width`, `height` in screen points), `display`, `desktop`, `focused`, `visible`, `hidden`, `minimized` and `fullscreen`. Unavailable fields are omitted, including `desktop` for windows on multiple Spaces.

### Name a window

Give the focused window a name so you can return to it after its title changes or it moves to another Space.

```sh
winch alias editor
winch focus -alias editor
winch snap left -alias editor
winch id editor | winch inspect
winch alias
winch unalias editor
```

Bind `winch alias -prompt` to a shortcut to edit the focused window’s aliases. Type a name and press Return to save or Escape to cancel. With an empty field, Return closes the editor without assigning a name. If another window owns the name, press Return again to confirm reassignment.

Click **×** on an alias to remove it immediately. With the field empty, press **Backspace** to select the last alias, **←** or **→** to move between aliases and **Backspace** again to remove the selection. **Escape** clears the selection first. Press it again to close the editor.

Use `-alias NAME` wherever you can use `-id ID`. Direct focus can switch Spaces, restore a minimized window or unhide its app. Other commands keep their usual behaviour.

`winch alias NAME` also accepts one distinct piped ID. An empty pipe or several matches leave the existing alias untouched and return an error.

```sh
winch find -app Safari -title Documentation | winch alias docs
```

Run `winch alias` to list names, IDs, apps and titles as tab-separated rows. `winch id NAME` prints the ID for that alias. Names are case-sensitive and can contain letters, numbers, dots, underscores and hyphens. A name cannot start with a hyphen.

Reuse a name to reassign it. Several names can refer to the same window. Aliases last for the current login session. Winch checks the window ID, owner and app launch time before using an alias. Closing a window or relaunching its app invalidates the alias.

### Read and set window geometry

```sh
winch geometry -header
winch geometry -x 50% -y 0 -w 50% -h 100%
winch geometry -right 20 -bottom 20 -w 800 -h 600 -smooth -print
winch find -app Safari | winch geometry -w 80% -json
```

With no frame options, `geometry` prints **id, x, y, w, h, display** in that order. Each window uses the top left of its own usable display area as zero, excluding the menu bar and Dock. X increases rightward and Y downward. The display with the largest window overlap owns the frame. `list` and `inspect` still use global coordinates.

Supply one or more options to change the frame in a single undo step. Use logical screen points or decimal percentages of usable width for `-x`, `-right` and `-w`, or usable height for `-y`, `-bottom` and `-h`. Winch rounds each final percentage edge to a whole point, so a window at `-x 33.3% -w 16.7%` ends where `-x 50%` starts. Width and height must be positive. Use `-right` instead of `-x` or `-bottom` instead of `-y` to inset the final window edge after resizing.

`-h` requires a height. Use `winch geometry -help` or `winch geometry --help` for help.

Omitted values stay unchanged where space permits. Winch fits changes inside the usable area by default. Use `-force` for overhang, such as `-x -20 -force`. Apps and macOS can still constrain the result. Changes are silent by default. To see the actual frame, choose one output option per command. Use `-print` for TSV, `-header` for TSV with column names or `-json` for JSON.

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
| `geometry` | `id x y w h display` | Same fields, one object for one requested ID or an array for zero or multiple IDs |
| `displays` | `display x y w h main pointer focused desktop` | Array with `display`, native `id`, full `frame`, `usable`, `main`, `pointer`, `focused`, active `desktop` and `desktopId` |
| `desktops` | `display desktop id active type` | Array with the same fields plus `shared` |

Display rows follow `-display` numbering. TSV gives usable bounds. Both JSON rectangles use `x`, `y`, `width` and `height` in global points from the main display’s top left. The flags identify the main display, the one under the pointer and the one containing the focused window. Focus can be unavailable without Accessibility access.

Desktops are ordered by display and then Mission Control position, including inactive Spaces. Types are `regular`, `fullscreen`, `other` or `unknown`. With separate Spaces disabled, each Space appears once with display `shared` (JSON `null` and `shared: true`). Filtering by any connected display includes that shared list. If Space information is unavailable, `desktops` fails and `displays` leaves active desktop fields unknown only for the affected displays.

Numbers start at 1 and can change after reordering or reconnecting displays. Treat native Core Graphics IDs as valid for the current display connection and Space IDs for the lifetime of that Space in this login session. Use current numbers for destinations.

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

`hide`, `unhide` and `quit` act once per app, even if several windows match. A single matching window is enough to quit the entire app. With `close` and `quit`, the app can still prompt to save changes or cancel the request.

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

`focus last` returns to the most recent other window focused by `winch focus` or `winch-switch`, switching Spaces if needed. It skips minimized windows and hidden apps until you restore or unhide them. Closed windows drop out of history. If a focus request fails temporarily, Winch stops and keeps the window in history for the next attempt.

If no visible window has focus, any direction picks the frontmost window on the pointer’s display. If that display is empty, Winch picks the frontmost window elsewhere.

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

### Clear the current Space with Zen

Press **Control–Option–Z** with the default shortcuts or run `winch zen` to keep the focused window visible. If no visible window has focus, Zen first focuses the frontmost window on the pointer’s display, falling back to other displays just like directional focus. On its Space, Winch minimizes the same app’s other windows and hides other apps with windows there. Hiding an app affects all its Spaces. With separate Spaces per display, Zen uses the focused window’s display.

Run it again from any Space to restore the windows, keeping your current focus. Winch tries to restore visible windows’ stacking order, skips closed or restored items and retries unreadable windows or unconfirmed hides on the next press.

When restoring minimized windows, Winch briefly places a snapshot over the focused window to reduce flicker. This uses the same Screen Recording permission as `winch-switch` thumbnails. Zen works without it, but the transition may be less smooth.

One dedicated shared-memory record per login lets each invocation exit when done.

### Pick a window visually

`winch-switch` opens a centered picker on the focused window’s display, falling back to the pointer’s display. It exits on selection or cancellation.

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

- Cycle with Tab or Shift-Tab, move with arrows, select with Return or a click, and cancel with Escape. Without `-hold`, repeated launches are ignored.
- Type an app name, window title or alias to open search in the footer. Select results with Tab or ↑/↓. Every word must match. Exact names, titles or aliases rank first, followed by consecutive words in query order, then other word, prefix and partial matches. Ties keep picker order.

With `-hold`, keep holding Command or Option and press one of these keys. Window and app actions require a visible selection and act once per press. During search these keys type normally.

| Key | Action |
| --- | --- |
| **S** | Start searching. Release the modifier and type. |
| **A** | Edit aliases for the selected window without switching to it. In `-app` mode this affects only the window shown. |
| **M** | Minimize or restore the selected window. A downward chevron marks minimized windows. |
| **H** | Hide or unhide the entire app. A slashed eye marks its hidden windows. |
| **W** | Close the selected window. In `-app` mode, the app’s next window takes its place if available. |
| **Q** | Quit the selected app. Winch leaves save prompts to the app. |

After **A**, release the modifier and edit as in `winch alias -prompt`. Return saves and Escape cancels the entry. Back in the picker, select another window and press **Command–A** or **Option–A** using the same modifier you opened the picker with. You can also type to search, press Return to switch or Escape to dismiss.

**M** and **H** keep the same card selected. Press the same key again to reverse the action. If the window is still minimized or its app is hidden, releasing the modifier dismisses the switcher without bringing it back. Use Tab or the arrow keys to select another window and switch as usual.

**Choose windows**

- `-desktop=current` (default) includes active Spaces on all displays. `-desktop=screen` limits results to the picker display’s active Space. Both include hidden apps. Selecting a hidden or minimized window unhides its app or restores it from the Dock and focuses it.
- `-desktop=all` uses private macOS Spaces APIs to include inactive Spaces and switch to the selection’s Space. A small number beside the title identifies an inactive Space when the window belongs to just one. Inactive windows may show only the app name until macOS supplies a title or preview. **W** can close a window on another Space without switching to it. If Winch can’t reach the window’s close button, it leaves the window alone.
- Visible windows on active Spaces come first, then visible windows elsewhere, then minimized and hidden windows. Each group sorts by focus, recency and macOS front-to-back order. `-app` keeps each app’s highest-ranked window. Login-session shared memory tracks up to 32 recent window identities.

**Appearance and permissions**

- `-style=thumbnails` is the default. `-style=icons` and `-style=list` skip capture and show a compact grid or single column. `-no-previews` shows compact labeled cards.
- `-thumbnail-size` sets maximum width in points (128–640, default 280). Previews keep their proportions. Winch balances centered rows and shortens the layout to avoid scrolling when possible.
- `-fade` takes 250 ms each way. Specify 0–500 ms with `-fade 180`, for example. Focus starts on confirmation, during fade-out. The panel appears and disappears instantly by default, with `-fade 0` or under Reduce Motion.
- **Accessibility** — Grant access when prompted, then reopen the picker.
- **Screen Recording** — Without access, `winch-switch` shows icons instead of thumbnails and Winch skips snapshots during Zen restores and desktop moves. Zen and desktop moves never request access. `winch-switch` requests access the first time you use thumbnails, before the picker opens. If you release the modifier during the prompt, press the shortcut again. macOS may attribute the request to your terminal or shortcut runner. Grant access to the app macOS shows. For the Winch login agent, run `winch-hotkey -reload` after granting access. From a terminal, use `winch-switch -request-preview-access`.

**Preview cache**

The picker opens with cached thumbnails or app icons. It shows the first batch of new previews together as soon as capture finishes or after 100 ms, whichever comes first. As you scroll, Winch loads previews for visible rows and prefetches one row above and below. Later previews appear as soon as they’re ready.

Winch refreshes on-screen thumbnails in the background, starting with the window you were using. It skips captures less than two seconds old. New images fade over the old ones unless Reduce Motion is on.

Off-screen windows keep their cached thumbnails. If a thumbnail is missing, Winch tries an off-screen capture and refreshes it the next time you open the picker with that window on-screen. If the picker sees a hidden or minimized window, it refreshes the thumbnail the next time it sees the window on-screen.

After the previously focused window, Winch prioritizes missing previews over older ones. Shared memory holds up to 64 compressed previews for the login session, evicting the oldest capture when full.

**Hold to switch**

The [default hotkey config](docs/winch-hotkey.md#configuration) includes both shortcuts. Command–Tab covers all desktops and Option–Tab covers active Spaces.

```text
cmd - tab         : winch-switch -desktop=all -hold=cmd
shift + cmd - tab : winch-switch -desktop=all -hold=cmd -reverse
alt - tab         : winch-switch -hold=option
shift + alt - tab : winch-switch -hold=option -reverse
```

Hold the modifier, tap Tab to cycle and release to focus. Add Shift to cycle backwards. `-reverse` opens the picker on the last card. If the picker is already open with the same `-hold` modifier, it steps back one card. You can change direction without releasing the modifier.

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

`prev` moves to the previous Space and `next` moves to the next one. At the first Space, `prev` exits silently with success. At the last Space, `next` does the same. An out-of-range Space number returns an error. If macOS omits a Space ID on the selected display, Winch refuses to switch because the destination could be wrong.

`last` returns to the Space Winch last left on the pointer’s display. Repeat to toggle between two Spaces, even if they’re far apart or Mission Control reorders them. If there’s no previous Space or it was deleted, nothing happens.

Winch remembers one previous Space per display for the login session. Switches through `winch desktop`, `winch move desktop`, `winch undo` and `winch-switch` update it. Native gestures and Mission Control switches don’t.

Numbers start at 1 and follow Mission Control’s left-to-right order, including full-screen Spaces. Recent-use sorting can change them. [Apple’s Spaces guide](https://support.apple.com/guide/mac-help/work-in-multiple-spaces-mh14112/mac)

Winch sends a completed swipe to the Dock for a near-instant switch, then verifies arrival. `winch-switch -desktop=all` uses the same gesture. Each command waits for the last switch before choosing its destination, so two quick presses can move two desktops.

### Smooth window changes

Window changes are instant by default. Add `-smooth` to animate a geometry change, move, snap, resize, summon or undo over 80 ms. Give a duration from 0 to 500 ms to adjust the timing. Zero disables animation. Space changes use their own transition, so `move desktop` does not accept `-smooth`.

```sh
winch snap left -smooth
winch move center -smooth 120
winch grow horizontal -step 100 -anchor left -smooth
winch undo -smooth
```

The window slows as it approaches its destination. Each change takes one undo step. With Reduce Motion enabled, changes stay instant. When you hold a shortcut in `winch-hotkey`, only the first press animates. Repeats skip the animation and overlapping steps do not queue.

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

Use `winch undo` to return the window to its previous desktop, position and size. Moves across displays scale the window.

- **Direction** — Move by `-step` up to the usable display edge. `-force` lets you go farther where macOS and the app allow.
- `move center` centers the window in the usable area.
- `move edge left|right|up|down` aligns one edge and preserves the other axis.
- `move display left|right|up|down|<number>` scales the window’s position and size proportionally between usable display areas. Winch prefers a display straight ahead and does nothing if there’s no display in that direction.
- `move desktop prev|next|<number>` moves the window on its own display, follows it and keeps it focused. Undo follows it back. Moving between desktops uses private macOS Spaces APIs and requires a window on a single regular desktop. With Screen Recording access, Winch briefly overlays a snapshot of the window during the move to reduce flicker.
- `prev` and `next` skip full-screen Spaces and stop silently at the ends. Numbers use the same Mission Control order as `winch desktop`, including full-screen Spaces. Selecting a full-screen Space or an out-of-range number returns an error.
- `summon` centers the window under the pointer. macOS or the app may adjust placement near edges.

To send a window to another display and then a desktop on that display, use the same window ID for both commands. Each change has its own undo step. The first change still applies if the second command fails.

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

When one edge reaches the usable screen boundary, growth continues on the opposite side until the window fills that axis. For example, `winch grow horizontal -step 48 -anchor left` grows 48 points to the right. If only 10 points fit, the window grows the remaining 38 to the left.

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

`left`, `center` and `right` use half the usable width and full height. `up` and `down` keep the window’s width and horizontal position and use half the usable height. Add `-fill` to `up` or `down` to span the usable width in one step. Corners take a quarter. `fill` uses the entire usable area. Apps may limit size or position.

Repeat a snap with `-cycle` to change the width or height.

- `-cycle` or `-cycle all` — ½ → ⅔ → ¾ → ¼ → ⅓
- `-cycle thirds` — ½ → ⅔ → ⅓
- `-cycle fourths` — ½ → ¾ → ¼

A fresh cycle starts at ½, even if you already arranged the window at that size by hand. Repeating the same snap advances from the last step Winch recorded for that window, even if the app limited its size. Moving or resizing the window resets the cycle.

Add `-smart` to pair two windows. With the starter shortcuts, press **Control–Option–1** twice to give Codex the left two thirds. Focus Firefox and press **Control–Option–3** once to give it the remaining third.

```sh
winch snap left -smart -cycle
winch snap left -smart -cycle
# Focus the other window.
winch snap right -smart
```

Winch remembers each direction independently for three minutes on the same Space and display. If the last left snap was ⅔, each new window you snap right with `-smart` starts at ⅓. Repeat with `-cycle` to advance that window through ½, ⅔ and so on. Snapping right leaves the left split and its timer unchanged.

If you change the left window from ⅔ to ¾, the next right snap adjusts its partner to ¼. Press again to cycle to ⅓. A newer snap on the opposite side only interrupts the cycle when the complementary size changes.

The same applies to up and down. Only the window taking the remaining space needs `-smart`. If the opposite snap belongs to the same window, has expired or falls outside the chosen preset, normal snapping applies.

`-gap` sets spacing in whole screen points and defaults to 0. `-gap 12` leaves 12 points between tiles with matching gaps and along the left, right and bottom edges. The top stays flush. For `up` and `down`, the gap applies only vertically unless you add `-fill`, which also applies the left and right margins.

### Undo a window change

```sh
winch undo
```

Restore the focused window’s position and size before its last geometry change, move, summon, resize or snap. For a desktop move, Winch also returns to the original Space by ID, even if its number changed. Repeat to step back through that window’s history.

If Winch cannot restore a change, it reports the failure and clears the undo history for that window. Other windows keep their history. If Winch cannot identify the focused window, acquire the lock or access history, it leaves history untouched.

Shared memory holds the last 50 frame and desktop changes across windows and up to 32 recently focused windows without a background helper. Winch matches windows by macOS window ID, process ID and app launch time. History starts empty at login. macOS releases the memory at reboot.

## Global hotkeys

New login agents restart automatically after exit and wait for missing permissions or a corrected config at startup. Use **Manage startup** in Winch.app to stop shortcuts.

Use `winch-hotkey -watch` to [identify a shortcut](docs/winch-hotkey.md#identify-a-shortcut) in the key inspector or `winch-hotkey -watch-cli` to stay in the terminal. Both intercept shortcuts while focused and print the key code and binding syntax. Press Escape to finish. Control–C also exits in terminal mode.

Use `winch-hotkey -status` to check the login listener and `winch-hotkey -config-path` to find its shortcuts. To validate a LaunchAgent before registering it, run `winch-hotkey -check-agent PLIST`.

Run `winch-hotkey -reload` to validate the login agent’s config and restart it. For a foreground listener, stop it with Control–C and start it again.

`winch-hotkey` takes inspiration from skhd and uses its syntax for ordinary key bindings to shell commands. [Setup guide](docs/winch-hotkey.md) · [Default shortcuts](docs/examples/hotkeys.conf)

`winch` and `winch-switch` also work with skhd and other runners that launch shell commands. [skhd compatibility and examples](docs/winch-hotkey.md#skhd-compatibility)

## License

[MIT License](LICENSE)
