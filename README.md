<p align="center">
  <img src="docs/assets/winch-terminal-hauler.png" width="640" alt="A pixel-art winch hauls a tilted green terminal window into alignment">
</p>

<h1 align="center">winch</h1>

<p align="center">Focus, move, resize, and snap macOS windows from the command line. Jump instantly between desktops and pick windows across Spaces with a keyboard-driven visual picker.</p>

## Build and install

Winch runs on **macOS 26 or later**. Build with Swift 6.2+ and the macOS 26 SDK from Xcode 26 or its Command Line Tools.

From the project directory, install `winch`, `winch-switch` and `winch-hotkey` in `~/.local/bin`.

```sh
make install
```

- **Custom location** — `make install PREFIX=/path/to/prefix` installs in the prefix’s `bin` directory.
- **Build only** — `make build`. Remove SwiftPM artifacts with `make clean`.
- **Updates** — rerun `make install`. A [consistent signing identity](docs/winch-hotkey.md#sign-local-builds) helps macOS recognize rebuilt binaries.

If `~/.local/bin` is missing from `PATH`, add this line to `~/.zshrc` and open a new terminal.

```sh
export PATH="$HOME/.local/bin:$PATH"
```

## Use

Winch needs **Accessibility** access. If you see `Accessibility permission required.`, enable your terminal or hotkey runner under **System Settings → Privacy & Security → Accessibility**. [Apple’s guide](https://support.apple.com/guide/mac-help/allow-accessibility-apps-to-access-your-mac-mh43185/mac)

For shortcuts, use `~/.local/bin/winch` with the arguments below. Move and resize default to `-step 10` in whole screen points. A window belongs to the display containing most of its area.

### Focus a window

```sh
winch focus left
winch focus right
winch focus up
winch focus down
winch focus last
```

`focus last` returns to the window you left with a Winch focus command. That window must still be visible. Repeat to switch back.

If no visible window has focus, any direction picks the frontmost window on the pointer’s display. If that display is empty, Winch picks the frontmost window elsewhere.

**Directional order**

- Winch tries windows ahead on this display, then a display in that direction, then an enclosing window extending farther or another window in the current stack.
- Right sorts by left edge, left by right edge, down by top edge and up by bottom edge. Ties stay stable within a stack.
- Left and right first consider windows that overlap vertically by at least half the shorter height. Both groups follow edge order.

**Overlapping windows**

- **Stacks** form when windows overlap by at least 90% of the larger window’s area. Winch starts with the frontmost window and cycles in stable order.
- **Nested windows** have at least 99% of their area inside a larger stack member. Winch skips those centered behind the focused window. A center at least 10% of the focused width or height ahead can take priority over a peer. For smaller advances, the nested window must be in front of the next peer. The next press resumes the cycle.
- **Fallback** — If focus fails, Winch tries overlapping windows on this display that share at least half the shorter span on the perpendicular axis. Centers at least 10% of the focused width or height ahead come first. Closer centers in either direction qualify if the window extends at least 16 points past the focused edge.

### Clear the current Space with Zen

Run `winch zen` to keep the focused window visible. On its Space, Winch minimizes the same app’s other windows and hides other apps with windows there. Hiding an app affects all its Spaces. With separate Spaces per display, Zen uses the focused window’s display.

Run it again from any Space to restore the windows, keeping your current focus. Winch tries to restore visible windows’ stacking order, skips closed or restored items and retries unreadable windows or unconfirmed hides on the next press.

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
- Type an app name or window title to open search in the footer. Select results with Tab or ↑/↓. Every word must match. Exact names or titles rank first, followed by consecutive words in query order, then other word, prefix and partial matches. Ties keep picker order.
- With `-hold`, press **S** while holding Command or Option, release the modifier, then type. Return switches and Escape cancels.

**Choose windows**

- `-desktop=current` (default) includes active Spaces on all displays. `-desktop=screen` limits results to the picker display’s active Space. Both include hidden apps. Selecting a hidden or minimized window unhides its app or restores it from the Dock and focuses it.
- `-desktop=all` uses private macOS Spaces APIs to include inactive Spaces and switch to the selection’s Space. Inactive windows may show only the app name until macOS supplies a title or preview.
- Visible windows on active Spaces come first, then visible windows elsewhere, then minimized and hidden windows. Each group sorts by focus, recency and macOS front-to-back order. `-app` keeps each app’s highest-ranked window. Login-session shared memory tracks up to 32 recent window identities.

**Appearance and permissions**

- `-style=thumbnails` is the default. `-style=icons` and `-style=list` skip capture and show a compact grid or single column. `-no-previews` shows compact labeled cards.
- `-thumbnail-size` sets maximum width in points (128–640, default 280). Previews keep their proportions. Winch balances centered rows and shortens the layout to avoid scrolling when possible.
- `-fade` takes 250 ms each way. Specify 0–500 ms with `-fade 180`, for example. Focus starts on confirmation, during fade-out. The panel appears and disappears instantly by default, with `-fade 0` or under Reduce Motion.
- **Accessibility** — Grant access when prompted, then reopen the picker.
- **Screen Recording** — Without access, thumbnails fall back to icons. Winch requests access after the picker closes. If you use `winch-hotkey`, grant it access and restart the listener to retry. From a terminal, use `winch-switch -request-preview-access`.

**Preview cache**

The picker opens with cached thumbnails or app icons. For cards showing icons, previews ready within 150 ms appear together. Later previews appear as soon as they’re ready, even if you haven’t selected the window.

Each fresh capture immediately replaces the displayed thumbnail and is cached for next time. The new image fades in over the old one unless Reduce Motion is on.

Winch prioritizes visible windows missing previews. Shared memory holds up to 64 compressed previews for the login session, evicting the oldest capture when full.

**Hold to switch**

Add one binding to your [hotkey config](docs/winch-hotkey.md#configuration). Command–Tab here includes every desktop.

```text
cmd - 0x30 : ~/.local/bin/winch-switch -desktop=all -hold=cmd
alt - tab : ~/.local/bin/winch-switch -hold=option
```

Hold the modifier, tap Tab to cycle and release to focus. The binding must consume every press, including macOS’s Command–Tab app shortcut.

### Switch desktops instantly

Jump to an adjacent or numbered Space on the pointer’s display, even if it’s empty.

```sh
winch desktop left
winch desktop right
winch desktop 1
```

Left and right stop at the ends. Numbers start at 1 and follow Mission Control’s left-to-right order, including full-screen Spaces. Recent-use sorting can change them. [Apple’s Spaces guide](https://support.apple.com/guide/mac-help/work-in-multiple-spaces-mh14112/mac)

Winch sends a completed swipe to the Dock for a near-instant switch, then verifies arrival. `winch-switch -desktop=all` uses the same gesture. Each command waits for the last switch before choosing its destination, so two quick presses can move two desktops.

### Move the focused window

```sh
winch move left -step 10
winch move down -step 25
winch move right
winch move right -step 40 -force
winch move center
winch move edge right
winch summon
```

Moves preserve window size. Use `winch undo` to restore the previous position.

- **Direction** — Move by `-step` up to the usable display edge. `-force` lets you go farther where macOS and the app allow.
- `move center` centers the window in the usable area.
- `move edge left|right|up|down` aligns one edge and preserves the other axis.
- `summon` centers the window under the pointer. macOS or the app may adjust placement near edges.

### Resize the focused window

```sh
winch increase horizontal -step 10
winch decrease vertical -step 20
winch increase vertical
winch increase horizontal -step 40 -anchor topLeft
winch decrease vertical -anchor bottom
```

`-step` changes the total width or height. Decreasing height by 20 moves both edges inward by 10. Growth splits evenly until one edge reaches the usable boundary, then continues on the other side. Apps may round sizes.

`-anchor` fixes a corner, edge midpoint or center. Growth stops when a moving edge hits the boundary. With `topLeft`, added width extends right. With `bottom`, decreasing height moves only the top.

Choose `topLeft`, `top`, `topRight`, `left`, `center`, `right`, `bottomLeft`, `bottom` or `bottomRight`.

### Snap the focused window

```sh
winch snap left
winch snap center
winch snap right
winch snap topLeft
winch snap topRight
winch snap bottomLeft
winch snap bottomRight
winch snap fill
winch snap center -cycle thirds
winch snap right -cycle -gap 12
winch snap topLeft -gap 12
```

`left`, `center` and `right` use half the usable width and full height. Corners take a quarter. `fill` uses the entire usable area. Apps may limit size or position.

**Cycle widths** by repeating a left, center or right snap.

- `-cycle` — ⅓ → ½ → ⅔ → ¾ → ¼
- `-cycle thirds` — ½ → ⅔ → ⅓
- `-cycle fourths` — ½ → ¾ → ¼

Winch matches the current frame to a step or starts at the first width. It remembers the requested step even if the app limits width.

`-gap` sets spacing in whole screen points and defaults to 0. `-gap 12` leaves 12 points between tiles with matching gaps and along the left, right and bottom edges. The top stays flush.

### Undo a window change

```sh
winch undo
```

Restore the focused window’s position and size before its last move, summon, resize or snap. Repeat to step back through that window’s history.

Shared memory holds the last 50 frame changes across windows and the previous focus target without a background helper. Winch matches windows by macOS window ID, process ID and app launch time. History starts empty at login. macOS releases the memory at reboot.

## Global hotkeys

`winch-hotkey` takes inspiration from skhd and uses its syntax for ordinary key bindings to shell commands. [Setup guide](docs/winch-hotkey.md) · [Example config](docs/examples/hotkeys.conf)

`winch` and `winch-switch` also work with skhd and other runners that launch shell commands. [skhd compatibility and examples](docs/winch-hotkey.md#skhd-compatibility)

## Development checks

```sh
make lint
make test
make build
```

- **Formatting** — `make lint` checks Swift sources and tests with the toolchain formatter. `make format` applies the repository style.
- **Tests** — The suite covers directional edge order, enclosing windows, stack cycling, pointer fallback, move, resize and snap geometry, and shared-memory history without Accessibility access.
- **Switcher** — From a logged-in macOS desktop, `make test-switcher` tests concurrent background launches, cycling and dismissal using sample cards and a separate lock. It runs invisibly without Accessibility or Screen Recording access. Use `WINCH_SWITCHER_TEST_VISIBLE=1 make test-switcher` to exercise the visible panel and real keyboard focus.

## License

[MIT License](LICENSE)
