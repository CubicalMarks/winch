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

[Download Winch for Mac](https://github.com/CubicalMarks/winch/releases/latest/download/winch-macos-arm64.dmg), open the disk image and drag **Winch.app** into **Applications** (or `~/Applications` for a per-user install). Open it there to start setup in Terminal.

- Optionally link `winch`, `winch-switch`, `winch-hotkey` and `winch-manage` in `~/.local/bin`. Answer **y** to add it to your zsh or bash PATH, then open a new terminal.
- [Shortcuts](docs/winch-hotkey.md) work without links. Setup offers the [default shortcuts](#shortcut-cheat-sheet) if you have no config. **Command–Tab** replaces the macOS app switcher with a window picker. **Fn–Control–Arrows** resize windows, overriding macOS tiling.
- Choose whether to start shortcuts now and at login. Grant Winch [window control](#window-control) and any requested Input Monitoring access. In Terminal, press **Return** to restart and verify shortcuts or **n** to finish without access. Thumbnails request Screen Recording on first use.

After first setup from Finder, try `winch snap left` and `winch undo` in the open Terminal window. That session works without permanent links.

### Manage Winch

Open **Winch.app** or run `winch-manage` in an interactive terminal to manage shortcuts, permissions and startup, repeat setup or uninstall.

Starting shortcuts during first setup normally shows the [menu bar hook](docs/winch-hotkey.md#menu-bar). Toggle it with option **4**. From the hook, edit, reload or pause shortcuts, toggle focus tracking, check for updates or quit until next login.

[Edit shortcuts](docs/winch-hotkey.md#edit-shortcuts) with `winch-hotkey -edit` to record keys, choose actions or enter shell commands. Use `winch-hotkey -edit-cli` for `$EDITOR`. Both accept `-config PATH`.

Click the version in the hook menu to open **About Winch**. Choose **Check for Updates…** to review and install GitHub’s latest stable release, or use `winch-manage` in Terminal. Even development builds check only on request.

<img src="website/about.png" width="376" alt="About Winch with documentation links and the Check for Updates button.">

Winch verifies the archive checksum and Developer ID signatures, replaces the app and restarts the loaded listener. If setup fails, it restores the previous app. Alternatively, replace Winch.app from the disk image and reopen it.

**Uninstall** preserves your shortcut config and shell profile. Move the app selected in Finder to the Trash to finish.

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

For manual zsh setup, add this to `~/.zshrc` (create if needed) and open a new terminal.

```sh
export PATH="$PATH:$HOME/.local/bin"
```

### Zsh completion

Setup offers Tab completion for `winch`, `winch-hotkey` and `winch-switch` when you link the commands. It leaves symlinked profiles alone.

For manual setup or `make install`, add this to `~/.zshrc`. If you already run `compinit`, insert only the first line before it.

```zsh
fpath+=("$HOME/.local/share/zsh/site-functions")
autoload -Uz compinit
compinit
```

In a new terminal, press **Tab** after `winch find -`, `winch list -`, `winch snap `, `winch focus `, `winch swap `, `winch-hotkey -menu ` or `winch-switch -style=`. With [window control](#window-control), zsh suggests aliases after `-alias`, `winch id` and `winch unalias`.

### Window control

In **System Settings → Privacy & Security**, enable **Winch** for shortcuts. For direct commands, enable your terminal or shortcut runner separately.

- **macOS 26** — Accessibility
- **macOS 27.0–27.2** — Device Control and Data Access
- **macOS 27.3 and later** — System & App Protection Override

If Winch is missing, click **+** and select the installed **Winch.app**.

Winch listens for shortcuts, runs your commands locally and manages windows. On macOS 27.3 and later, review the [full override dialog](https://support.apple.com/en-us/149699) before granting access. It lists all permissions, including reading private data and controlling other apps.

Turn off **Live Updates** in the Winch indicator for a quieter menu bar. Permissions stay unchanged.

## Shortcut cheat sheet

The [starter config](docs/examples/hotkeys.conf) enables 31 shortcuts. **The five desktop shortcuts are disabled by default.**

`⌃` Control · `⌥` Option · `⌘` Command · `⇧` Shift · `⌫` Backspace

| Hold | ← | → | ↑ | ↓ |
| --- | --- | --- | --- | --- |
| `⌃ ⌥` | Snap left | Snap right | Snap top | Snap bottom |
| `⌃ ⌘` | Focus left | Focus right | Focus up | Focus down |
| `⌃ ⌥ ⌘` | Move left | Move right | Move up | Move down |
| `fn ⌃` | Narrower | Wider | Shorter | Taller |

Move by 64 points or resize by 56. Opposite snaps share the split. Vertical snaps preserve width.

| Hold | Top left | Top right | Bottom left | Bottom right |
| --- | --- | --- | --- | --- |
| `⌃ ⌥` | `U` | `I` | `J` | `K` |

| Shortcut | Action |
| --- | --- |
| `⌃ ⌘ Return` | Focus the previous window |
| `⌃ ⌥ Return` | Fill the display |
| `⌃ ⌥ ⌘ Return` | Summon the window to the pointer |
| `⌃ ⌥ F` | Snap to a full-height center column |
| `⌃ ⌥ C` | Center without resizing |
| `⌃ ⌥ ⌫` | Undo |
| `⌃ ⌥ Z` | Toggle Zen |
| `⌘ Tab` / `⇧ ⌘ Tab` | Switch windows across all Spaces, forward / backward |
| `⌥ Tab` / `⇧ ⌥ Tab` | Switch windows on active Spaces, forward / backward |

Repeat a snap with `⌃ ⌥` and an arrow or `F` to cycle through ½ → ⅔ → ¾ → ¼ → ⅓.

**Desktop shortcuts (disabled by default)** — Uncomment the bindings you want under `Optional desktops` in `hotkeys.conf` and reload shortcuts in Winch.app.

| Shortcut | Action |
| --- | --- |
| `⌃ ,` / `⌃ .` | Switch to the previous / next desktop |
| `⌃ Return` | Return to the last desktop |
| `⌃ ⌥ ⌘ ,` / `⌃ ⌥ ⌘ .` | Move the window to the previous / next desktop and follow it |

## Use

Use single-dash options in scripts and shortcuts. Replace `--hold=cmd` with `-hold=cmd`, for example. `--help` and `--version` still work.

`winch`, `winch-switch` and `winch-hotkey` all show their version with `-version` or `-help`, without macOS permissions. [Changelog](https://github.com/CubicalMarks/winch/blob/main/CHANGELOG.md)

Try `winch -help` for an overview or `winch find -help` for options and examples. Read `man winch` after linking commands or running `make install`, or `man ./docs/winch.1` from a checkout.

`winch -check-accessibility` exits silently with 0 for granted access or 1 otherwise.

Use the same `winch` commands in shortcuts. Move and resize default to `-step 10` in whole screen points. Windows belong to the display they overlap most.

### Focus a window

```sh
winch focus left
winch focus right
winch focus up
winch focus down
winch focus last
winch focus last -visible
```

`winch focus last` (**Control–Command–Return** by default) returns to the previous window across Spaces. Repeat to switch back.

Use `winch focus last -visible` to stay on the current Spaces across all displays. Covered windows count. Windows on other Spaces stay in history.

By default, first-time shortcut setup includes clicks and macOS app switches in focus history. To track only `winch focus` and `winch-switch`, uncheck [Track Window Focus](docs/winch-hotkey.md#focus-tracking) in the hook menu or run `winch-hotkey -track-focus off`.

`focus last` drops closed windows and skips minimized windows and hidden apps until visible again. Temporary focus failures stop the command without dropping the window.

With no window focused, any direction selects the frontmost window, preferring the display under the pointer. `focus last` does the same if history has no available window.

<details>
<summary>How Winch ranks windows</summary>
<div>

- Winch tries windows ahead on this display, then a display in that direction, then an enclosing window extending farther or a stack peer.
- Left and right prefer the same row, up and down the same column. Alignment requires sharing at least half the shorter height or width.
- Among aligned windows crossing a line 16 points beyond the focused edge, the frontmost determines whether to stay nearby or move on. Nearby windows overlap by at least half the larger area. Winch follows edge order within that region, visiting nearby windows before moving on.
- Other forward windows follow edge order, aligned before diagonal. Stack peers precede overlapping diagonals. Right compares left edges, left compares right edges, down compares top edges and up compares bottom edges.

**Overlapping windows**

- **Reachability** — When two windows compete, Winch checks one overlapping alternative outside a stack. It may take priority if no ordinary directional move on this display reaches it.
- **Stacks** form when two windows overlap by at least 90% of the larger window’s area. Winch enters at the frontmost window. Repeated presses in the same direction visit remaining peers before leaving. Starting inside a stack favours a directional neighbour.
- **Nested windows** lie at least 99% inside a larger stack member. Winch normally skips those centered behind the focused window. A center at least 10% of the focused width or height ahead can outrank a peer. Smaller advances require being in front of the next peer. With no other destination, Winch cycles through covered windows too, once per lap in the same order. Changing direction, focusing another window or changing stack membership resets the cycle.
- **Fallback** — If focus fails, Winch tries overlapping windows on this display sharing at least half the shorter perpendicular span. Centers at least 10% of the focused width or height ahead come first. Closer centers in either direction qualify if the window extends 16 points or more beyond the focused edge. Last comes the backmost overlapping window whose two edge offsets along the travel axis total less than 16 points.

</div>
</details>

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

**macOS 27.3 and later** — Move the focused window without `-id`, `-alias` or piped IDs. Keep **Control–Left** and **Control–Right** enabled in **Keyboard → Keyboard Shortcuts → Mission Control** for stepwise moves.

On a single display or with shared Spaces, longer moves and undo can jump across full-screen Spaces using **Switch to Desktop N**. Winch can briefly enable a default shortcut. Disabled custom shortcuts stay off. Stepwise moves cannot cross full-screen Spaces.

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

`-step` changes total width or height (default 10 points). Both edges move equally unless `-anchor` fixes a corner, edge midpoint or center. Apps may round sizes.

Growth continues at the opposite edge until that axis fills. `winch grow horizontal -step 48 -anchor left` grows right by 48 points. If only 10 fit, 38 go left.

Choose `topLeft`, `top`, `topRight`, `left`, `center`, `right`, `bottomLeft`, `bottom` or `bottomRight`.

`increase` and `decrease` remain aliases for `grow` and `shrink`.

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

`left`, `center` and `right` use half width and full height. `up` and `down` use half height, preserving width and horizontal position unless `-fill` requests full width. Corners take a quarter. `fill` uses the entire usable area. Apps may constrain placement or size.

Repeat a snap with `-cycle` to change the width or height.

- `-cycle` or `-cycle all` — ½ → ⅔ → ¾ → ¼ → ⅓
- `-cycle thirds` — ½ → ⅔ → ⅓
- `-cycle fourths` — ½ → ¾ → ¼

Cycles start at ½, even for manually sized half windows. Repeating advances from the last recorded step, even if the app constrained it. Moving or resizing resets the cycle.

`-smart` pairs windows. With starter shortcuts, press **Control–Option–←** twice for Codex on the left ⅔. Focus Firefox and press **Control–Option–→** once for the remaining ⅓.

```sh
winch snap left -smart -cycle
winch snap left -smart -cycle
# Focus the other window.
winch snap right -smart
```

Winch remembers splits per Space and display without a timeout. Snapping a window right clears its left snap, and vice versa. The same applies to up and down. Older splits can drop out of the shared history. After a ⅔ left snap, new `-smart` right snaps start at ⅓. Repeating with `-cycle` advances through ½, ⅔ and so on without changing the left split.

Change the left window to ¾ and the next right snap takes ¼. Press again for ⅓. A newer opposite snap interrupts cycling only if the complementary size changes.

This also works vertically. Only the complementary snap needs `-smart`. Normal snapping applies if the opposite snap is missing, belongs to the same window or falls outside the preset. If the last opposite window closes, new snaps start at ½ without looking back to older splits. Hidden and minimized windows still count.

`-gap` sets spacing in whole points (default 0). `-gap 12` leaves 12 points between tiles with matching gaps and along the left, right and bottom edges. The top stays flush. For `up` and `down`, gaps apply only vertically unless `-fill` adds side margins.

### Swap two windows

```sh
winch swap right -smooth
winch swap last
winch undo
```

`left`, `right`, `up` and `down` exchange positions and sizes with the window `focus` would select. `last` uses the most recently focused other window still on screen, skipping hidden and minimized windows without switching Spaces.

Winch raises the original window if still focused. Apps may limit or round sizes. Only changed windows get undo steps. Without an eligible window, nothing moves.

### Undo a window change

```sh
winch undo
```

Restore the focused window’s frame before its last geometry change, move, swap, summon, resize or snap. Desktop moves return to the original Space by ID, even after renumbering. Repeat for earlier changes.

Undo a swap from either window to restore both. If either frame changed or the partner is unavailable or has a newer change, only the requested window steps back. Piping both IDs undoes one step each.

Failed restores report an error and clear only that window’s history. History survives failures to identify the focused window, acquire the lock or access history.

Shared memory holds 50 frame and desktop changes across windows and 32 recently focused windows without a background helper. Winch matches window ID, process ID and app launch time. History starts empty at login. macOS releases memory at reboot.

### Pick a window visually

`winch-switch` centers on the focused window’s display or, failing that, the pointer’s. Selecting or cancelling closes it.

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

- Cycle with Tab or Shift-Tab, move with arrows, select with Return or a click, cancel with Escape. Without `-hold`, repeated launches do nothing.
- Type an app name, title or alias to search in the footer. Navigate with Tab or ↑/↓. All words must match. Exact matches rank first, then consecutive words in query order, then word, prefix and partial matches. Ties keep picker order.

With `-hold`, hold Command or Option. Window and app actions require a visible selection and run once per press. During search, these keys type normally.

| Key | Action |
| --- | --- |
| **S** | Start searching. Release the modifier and type. |
| **A** | Edit aliases for the selected window without switching to it. In `-app` mode this affects only the window shown. |
| **M** | Minimize or restore the selected window. A downward chevron marks minimized windows. |
| **H** | Hide or unhide the entire app. A slashed eye marks its hidden windows. |
| **W** | Close the selected window. In `-app` mode, the app’s next window takes its place if available. |
| **Q** | Quit the selected app. Winch leaves save prompts to the app. |

After **A**, release the modifier and edit as in `winch alias -prompt`. Return saves, Escape cancels. To edit another window, select it and press **A** with the original modifier. Back in the picker, type to search, Return to switch or Escape to dismiss.

**M** and **H** keep the card selected. Press again to reverse. Releasing the modifier leaves minimized windows and hidden apps alone. Select another card with Tab or arrows first to switch elsewhere.

**Choose windows**

- `-desktop=current` (default) includes active Spaces on all displays. `-desktop=screen` limits this to the picker’s display. Both include hidden apps. Selecting a window unhides its app or restores it from the Dock before focusing it.
- `-desktop=all` uses private macOS APIs to include inactive Spaces and switch to the selection’s Space. A circled number marks windows on a single inactive Space. Only the app name may appear until macOS supplies a title or preview. **W** closes without switching Spaces if the close button is accessible. Otherwise nothing changes.
- The focused window comes first, then the most recently focused windows across the selected Spaces. With `-desktop=all`, the previous window can be on another Space. Windows without history follow in discovery order. Hidden and minimized windows come last, also by recency. `-app` keeps each app’s top window. Shared memory tracks 32 recent window identities per login.

**Appearance and permissions**

- `-style=thumbnails` is the default. `-style=icons` and `-style=list` skip capture for a compact grid or single column. `-no-previews` shows compact labeled cards.
- `-thumbnail-size` caps width in points (128–640, default 280). Winch preserves proportions, balances centered rows and reduces height to avoid scrolling where possible.
- `-fade` animates opening and closing over 250 ms each (0–500 ms, e.g. `-fade 180`). Focus starts on confirmation during fade-out. Changes are instant by default, with `-fade 0` or under Reduce Motion.
- **Accessibility** — Allow [window control](#window-control), then reopen the picker.
- **Screen Recording** — The first thumbnail picker requests access. Grant it to the named app, often your terminal or shortcut runner. For the login agent, run `winch-hotkey -restart` afterward. Repeat the shortcut if you released the modifier. To request access from Terminal, run `winch-switch -request-preview-access`. Without access, the picker shows icons. Zen restores and desktop moves skip snapshots without prompting.

<details>
<summary>How previews load</summary>
<div>

Cached thumbnails or icons appear first. The first batch appears together after capture or 100 ms, whichever comes first. Later previews appear as they’re ready. Scrolling loads visible rows and prefetches one row above and below.

When the picker opens, Winch refreshes previews at least two seconds old. It starts with the previously focused window, then prioritizes missing previews over stale ones. New previews fade in unless Reduce Motion is on.

Windows on inactive Spaces come last. Winch keeps the cached thumbnail if capture fails or returns a blank image. Hidden and minimized windows keep their cached previews until they return on-screen.

Shared memory holds 64 compressed previews per login session, evicting the oldest capture first.

</div>
</details>

**Hold to switch**

The [default hotkey config](docs/winch-hotkey.md#configuration) binds Command–Tab across all desktops and Option–Tab across active Spaces.

```text
cmd - tab         : winch-switch -desktop=all -hold=cmd
shift + cmd - tab : winch-switch -desktop=all -hold=cmd -reverse
alt - tab         : winch-switch -hold=option
shift + alt - tab : winch-switch -hold=option -reverse
```

Hold the modifier, tap Tab to cycle and release to focus. Add Shift to reverse. `-reverse` starts on the last card or steps back if the picker is open with the same `-hold` modifier.

To restore native switching both ways, comment out Command–Tab and Shift–Command–Tab and reload the listener.

### Switch desktops instantly

Jump to an adjacent, numbered or last-used Space, even if empty. Defaults to the pointer’s display. Override with `-display N`.

```sh
winch desktop prev
winch desktop next
winch desktop last
winch desktop 1
winch desktop 3 -display 2
```

`prev` and `next` succeed silently at the ends. Out-of-range numbers return an error. Winch refuses to switch if macOS omits a Space ID on that display.

`last` returns to the Space Winch last left on that display. Repeat to toggle, even after reordering. Missing or deleted Spaces do nothing.

Winch remembers one previous Space per display per login. `winch desktop`, `winch move desktop`, `winch undo` and `winch-switch` update it. Native gestures and Mission Control don’t.

Numbers start at 1 and follow Mission Control’s left-to-right order, including full-screen Spaces. Recent-use sorting can change them. [Apple’s Spaces guide](https://support.apple.com/guide/mac-help/work-in-multiple-spaces-mh14112/mac)

Winch sends a completed swipe to the Dock, then verifies arrival. `winch-switch -desktop=all` does the same. Each command waits for the previous switch before choosing a destination, so two quick presses can move two desktops.

### Clear the current Space with Zen

`winch zen` (**Control–Option–Z** by default) keeps the focused window visible. Without focus, Zen picks the frontmost visible window on the pointer’s display, then tries other displays. On the focused Space, Zen minimizes the app’s other windows and hides other apps with windows there. Hiding affects all Spaces. With separate Spaces, Zen uses the focused window’s display.

Repeat from any Space to restore windows without changing focus. Winch tries to restore stacking order, skips closed or restored items and retries unreadable windows or unconfirmed hides on the next press.

With the same Screen Recording permission as `winch-switch` thumbnails, Zen overlays a snapshot of the focused window during restore to reduce flicker. Zen works without it.

One dedicated shared-memory record per login lets each invocation exit when done.

### Smooth window changes

Changes are instant by default. `-smooth` animates geometry changes, moves, swaps, snaps, resizes, summons and undo over 100 ms (0–500 ms, zero disables). `move desktop` has its own transition and rejects `-smooth`.

```sh
winch snap left -smooth
winch move center -smooth 120
winch grow horizontal -step 100 -anchor left -smooth
winch undo -smooth
```

Winch targets the maximum refresh rate of the display where the window starts (60 Hz fallback). Both windows in a swap use the source window’s rate. Slow apps may skip frames.

Windows slow near their destination. Each change takes one undo step. Reduce Motion disables animation. Holding a `winch-hotkey` shortcut animates only the first press. Overlapping steps never queue.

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

### Find and target windows

Preview matches with `winch list` (ID, app and title). Pipe `winch find` results (one ID per line) into another command.

```sh
winch list github
winch list -fuzzy vsc
winch find -regex -app '^(Safari|Firefox)$'
winch find -exact -app Safari
winch find -app Safari -title GitHub | winch snap left
winch find -app Terminal -visible | winch move right
winch id | winch inspect
```

`winch id` and `winch focused` ignore stdin and print the focused window’s ID. Save it to target that window after focus changes.

```sh
id=$(winch id)
winch snap right -id "$id"
winch undo -id "$id"
winch focus -id "$id"
```

IDs are temporary. Winch checks ID, owner and app launch time during a batch. macOS can reuse IDs after windows close.

**Filters**

`list` and `find` search the app name or title for a case-insensitive substring. Use `-app` or `-title` to narrow the search. All supplied filters must match.

**Script compatibility** — `-app Safari` now also matches Safari Technology Preview. Use `-exact -app Safari` for a full name. Since `-exact` also applies to titles, use `winch find -regex -app '^Safari$' -title GitHub` to keep a partial title match.

Choose at most one mode for all text arguments. Each ignores case. By default, `*` and `?` are literal.

- `-exact` matches the entire field.
- `-regex` searches anywhere in the field. Use `^` and `$` to anchor the pattern.
- `-fuzzy` matches characters in order, allowing gaps (`vsc` matches Visual Studio Code). It returns **all** matches, ranking whole fields, prefixes, substrings and scattered letters in that order. Ties keep the usual window order.

For a bare fuzzy search, the better of the app and title scores wins. With multiple text filters, Winch adds their scores. Other filters never affect ranking.

| Filter | Match |
| --- | --- |
| `TEXT` | App name or window title |
| `-app TEXT` | App name |
| `-title TEXT` | Window title |
| `-bundle ID`, `-pid PID` | Exact bundle identifier or process ID |
| `-display N` | Display containing most of the window, numbered from 1 in the active display list |
| `-desktop N` | Space number on its display, including inactive Spaces. Combine with `-display` to narrow it down |
| `-desktop all` | Search active and inactive Spaces across displays |
| `-visible` | On screen, even if covered |
| `-hidden`, `-minimized` | App hidden or window minimized, respectively |

`-desktop` requires macOS Space information.

By default, Winch searches active Spaces across displays, including hidden and minimized windows reported by regular apps. In the usual order, the focused window comes first, then on-screen windows front to back, then others by ID. Slow apps may omit results. On inactive Spaces, missing titles or Accessibility controls may require `focus` before geometry changes.

**Pipelines**

Pipe IDs to `inspect`, `geometry`, `move`, `summon`, `grow`, `shrink`, `snap`, `undo` or the [window and app actions](#manage-windows-and-apps). Direct `focus` requires one distinct ID and can restore minimized or hidden windows. Directional focus, `focus last`, `swap`, `zen` and desktop navigation ignore stdin. On macOS 27.3 and later, `move desktop` requires the focused window.

Winch reads pipes and stream sockets to EOF before acting. Send one positive decimal ID per line. Malformed input rejects the batch. Duplicates run once in first-seen order. Empty pipes change nothing. Winch reports unavailable IDs on stderr and continues. Success is silent.

A terminal or `/dev/null` targets the focused window. Override pipes with `-focused`, `-id ID` or `-alias NAME`. Use `cat ids | winch inspect` for files. Winch rejects direct redirection to avoid acting on the focused window.

`find` exits 0 for matches, 1 for none and 2 on error. Other commands exit 0 on success and 1 on error, including partial failure. Empty lists succeed, as do empty pipes except for direct `focus` and `alias NAME`. Shells usually report the last command’s status.

**Output for scripts**

```sh
winch list | fzf | cut -f1 | winch summon
winch list -json | jq -r '.[] | select(.frame.width > 1500) | .id' | winch snap center
winch inspect -json
```

`list` writes headerless TSV, escaping backslashes, tabs, carriage returns and newlines as `\\`, `\t`, `\r` and `\n`. Missing titles are empty. `inspect` describes focused or selected windows.

`list -json` returns an array. For one distinct requested ID, `inspect -json` writes an object on success and nothing on failure. For zero or multiple distinct IDs, it returns an array of successes in input order, even if only one succeeds.

Records include `id`, `pid`, `app`, `bundle`, `title`, `frame` (`x`, `y`, `width`, `height` in screen points), `display`, `desktop`, `focused`, `visible`, `hidden`, `minimized` and `fullscreen`. Unavailable fields are omitted, including `desktop` for windows on multiple Spaces.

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

Bind `winch alias -prompt` to edit the focused window’s aliases. Return saves or closes an empty prompt. Press Return again to confirm reassignment from another window. Escape cancels.

Click **×** to remove an alias immediately. In an empty field, **Backspace** selects the last alias. Navigate with **←/→** and press **Backspace** again to remove it. **Escape** clears selection, then closes the editor.

Use `-alias NAME` anywhere `-id ID` works. Direct focus can switch Spaces, restore windows or unhide apps. Other commands behave as usual.

`winch alias NAME` requires exactly one distinct ID when piped. Invalid input leaves the alias unchanged.

```sh
winch find -app Safari -title Documentation | winch alias docs
```

`winch alias` lists names, IDs, apps and titles as TSV. `winch id NAME` prints the matching ID. Names are case-sensitive and allow letters, numbers, dots, underscores and hyphens except a leading hyphen.

Windows can have multiple names. Reuse a name to reassign it. Winch checks ID, owner and app launch time before use. Aliases expire on logout, window closure or app relaunch.

### Read and set window geometry

```sh
winch geometry -header
winch geometry -x 50% -y 0 -w 50% -h 100%
winch geometry -right 20 -bottom 20 -w 800 -h 600 -smooth -print
winch find -app Safari | winch geometry -w 80% -json
```

Without frame options, `geometry` prints **id, x, y, w, h, display**. Coordinates start at the usable top left (excluding menu bar and Dock) of the display with most overlap. X increases rightward, Y downward. `list` and `inspect` use global coordinates.

Combine options for one undo step. Specify points or decimal percentages of usable width (`-x`, `-right`, `-w`) or height (`-y`, `-bottom`, `-h`). Winch rounds final percentage edges to whole points, so `-x 33.3% -w 16.7%` ends where `-x 50%` starts. Sizes must be positive. Substitute `-right` for `-x` or `-bottom` for `-y` to inset from those edges.

`-h` requires a height. Use `winch geometry -help` or `winch geometry --help` for help.

Winch fits changes within the usable area, preserving omitted values where possible. `-force` allows overhang (e.g. `-x -20 -force`), subject to app and macOS limits. Changes are silent unless you request the actual frame with `-print` (TSV), `-header` (labeled TSV) or `-json`.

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

Queries include empty destinations. Like `geometry`, they default to headerless TSV. Add `-header` for column names or `-json` for structured output. TSV uses 1/0 for flags and `-` for missing values, JSON uses booleans and `null`.

| Command | Columns in order | JSON |
|---|---|---|
| `geometry` | `id x y w h display` | Same fields, with the same object, array and failure rules as `inspect -json` |
| `displays` | `display x y w h main pointer focused desktop` | Array with `display`, native `id`, full `frame`, `usable`, `main`, `pointer`, `focused`, active `desktop` and `desktopId` |
| `desktops` | `display desktop id active type` | Array with the same fields plus `shared` |

Rows follow `-display` numbering. TSV shows usable bounds. Both JSON rectangles use `x`, `y`, `width` and `height` in global points from the main display’s top left. Flags identify the main, pointer and focused-window displays. Focus may be unavailable without Accessibility.

Desktops are ordered by display and then Mission Control position, including inactive Spaces. Types are `regular`, `fullscreen`, `other` or `unknown`. With separate Spaces disabled, each Space appears once with display `shared` (JSON `null` and `shared: true`). Filtering by any connected display includes that shared list. If Space information is unavailable, `desktops` fails and `displays` leaves active desktop fields unknown only for the affected displays.

Destination numbers start at 1 and can change after reordering or reconnecting displays. Use current numbers. Core Graphics IDs last for the connection and Space IDs for that Space’s lifetime within the login session.

## Global hotkeys

New login agents restart after exit and wait for permissions or a valid config at startup. Stop shortcuts via **Manage startup** in Winch.app.

| `winch-hotkey` option | Action |
| --- | --- |
| `-watch`, `-watch-cli` | [Identify a shortcut](docs/winch-hotkey.md#identify-a-shortcut) in the inspector or Terminal. Both intercept shortcuts while focused and print the key code and binding. Escape exits either mode. Control–C also exits terminal mode. |
| `-check [PATH]` | Validate the default or specified config. |
| `-status`, `-config-path` | Show listener status or locate its config. |
| `-check-agent PLIST` | Validate a LaunchAgent before registration. |
| `-pause`, `-resume` | Suspend or resume shortcuts even with the hook hidden. |
| `-reload` | Validate bindings and request confirmation from the running login listener. |
| `-restart` | Restart the login listener. For foreground listeners, stop with Control–C and start again. |

`winch-hotkey` uses skhd syntax for ordinary shell bindings. `winch` and `winch-switch` work with any runner that launches shell commands.

[Setup guide](docs/winch-hotkey.md) · [Default shortcuts](docs/examples/hotkeys.conf) · [skhd compatibility and examples](docs/winch-hotkey.md#skhd-compatibility)

## License

Built by [Marcus Libäck](https://terminal.se/).

[MIT License](LICENSE)
