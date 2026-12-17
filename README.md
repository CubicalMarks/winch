<p align="center">
  <img src="docs/assets/winch-terminal-hauler.png" width="640" alt="A pixel-art winch hauls a tilted green terminal window into alignment">
</p>

<h1 align="center">winch</h1>

<p align="center">Focus, move, resize, and snap macOS windows from the command line. Jump instantly between desktops and pick windows across Spaces with a keyboard-driven visual picker.</p>

## Build and install

Winch requires macOS 26 or later. To build it, use Swift 6.2 or later and the macOS 26 SDK, available with Xcode 26 or its Command Line Tools.

Run `make install` from the project directory to build and install `winch`, `winch-switch`, and `winch-hotkey` in `~/.local/bin`.

```sh
make install
```

Use `make build` to build without installing and `make clean` to remove SwiftPM build artifacts. To install somewhere else, pass `PREFIX=/path/to/prefix` to `make install`. The executables go in the prefix's `bin` directory.

If `~/.local/bin` is missing from your `PATH`, add this line to `~/.zshrc` and open a new terminal.

```sh
export PATH="$HOME/.local/bin:$PATH"
```

Run `make install` again after updating the source. For repeated local rebuilds, use a [consistent signing identity](docs/winch-hotkey.md#sign-local-builds) so macOS can recognize the updated binaries.

Run `make test-switcher` from a logged-in macOS desktop to test concurrent background launches, cycling, and dismissal without showing a window. The test uses sample window cards and its own lock, and doesn’t need Accessibility or Screen Recording access. Use `WINCH_SWITCHER_TEST_VISIBLE=1 make test-switcher` to also exercise the visible panel and real keyboard focus.

## Use

Winch needs Accessibility access. If you see `Accessibility permission required.`, open **System Settings → Privacy & Security → Accessibility** and enable access for the app launching Winch, such as your terminal or hotkey runner. [Apple's Accessibility settings guide](https://support.apple.com/guide/mac-help/allow-accessibility-apps-to-access-your-mac-mh43185/mac)

For keyboard shortcuts, use `~/.local/bin/winch` with the arguments shown below. Move and resize accept `-step` in whole screen points and default to 10. A window that spans displays belongs to the one containing most of its area.

### Focus a window

Switch focus to a window in the requested direction.

```sh
winch focus left
winch focus right
winch focus up
winch focus down
winch focus last
```

- `focus last` returns to the window you left with a Winch focus command. Press it again to switch back. The previous window must still be visible.
- If no visible window is focused, any direction picks the frontmost window on the pointer’s display. If that display has no windows, Winch picks the frontmost window it can find.
- Right orders windows by their left edge, left by their right edge, down by their top edge, and up by their bottom edge. Windows that share an edge keep a consistent order as focus changes within a stack.
- Left and right prefer windows that overlap vertically by at least half the shorter window's height. Edge order applies within each group.
- Winch tries forward windows on the current display first. At the end of that order, it can cross to a display in the requested direction, then fall back to an enclosing window that extends farther in that direction or cycle within the current stack.
- Windows that overlap by at least 90% of the larger window's area form a stack. Winch enters a stack at its frontmost window and cycles through its peers in a stable order. A smaller window is nested when at least 99% of its own area lies inside a stack member. A nested window whose center is behind the focused window along the requested axis is skipped. A nested window whose center is at least 10% of the focused window’s width or height ahead can take priority over an overlapping peer. For smaller shifts, the nested window gets priority when it sits in front of the next peer. The next press resumes the peer cycle.
- If Winch cannot focus any of those candidates, it tries overlapping windows on the same display with at least half the shorter span overlapping on the other axis. It first tries windows whose centers are at least 10% of the focused window’s width or height ahead. Then it tries windows whose centers are closer than that in either direction and whose frames extend at least 16 screen points past the focused edge.

### Clear the current Space with Zen

Run `winch zen` to keep the focused window visible, hide the other apps with windows on its current Space, and minimize the focused app’s other windows on that Space. When displays have separate Spaces, Zen starts from the focused window’s display. Hiding an app also hides its windows on other Spaces.

Run `winch zen` again, even from a different Space, to restore what Winch changed and keep focus on the window you were using when you ran restore. Zen also tries to recover the original front-to-back order of windows that are still visible. Zen uses a single session for the login and skips apps and windows that are gone or already restored. If a hide is still unconfirmed or a window cannot be read, Zen restores the other items and keeps the unresolved entries for another press. Zen keeps its restore record in a dedicated login-session shared-memory region, so each invocation can exit immediately after its work completes.

### Pick a window visually

`winch-switch` centers the keyboard-driven picker on the focused window’s display. If there’s no focused window on a display, the picker uses the display under the pointer. The process exits when you select a window or cancel.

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

- Tab and Shift-Tab cycle, the arrow keys move through the grid, Return focuses the selection, and Escape dismisses the picker. You can also click a card.
- When opened without `-hold`, type to search app names and window titles. Every search word must match. Exact names and titles rank first, then consecutive words in query order, then other word, prefix, and partial matches. Ties follow the original switcher order. The search field appears in the footer when you start typing. Use Tab or the up and down arrows to select a result.
- In hold-to-switch mode, press **S** while holding Command or Option. Then release the modifier, type your search, and press Return to switch or Escape to cancel.
- Without `-hold`, repeated launches are ignored. Use Tab or the arrow keys to navigate.
- `-app` shows one window per app. `-desktop=current` is the default and shows windows from the active Spaces on all displays. `-desktop=screen` limits the list to the active Space on the display where the picker opens. Both include windows from hidden apps on the selected Spaces. Selecting a hidden window unhides its app.
- `-desktop=all` adds windows on inactive macOS Spaces and switches to the destination Space when you select one. This mode uses private macOS Spaces APIs. An inactive window may show only its app name until macOS provides a window title or preview.
- The picker includes minimized windows. Selecting one restores it from the Dock and focuses it.
- `-thumbnail-size` sets the maximum thumbnail width in screen points, from 128 to 640. The default is 280. Previews keep their window’s proportions. The picker balances centered rows and uses a shorter arrangement when that avoids scrolling.
- `-fade` fades the panel in and out over 250 ms each way. Use `-fade 180` for a custom duration in milliseconds, from 0 to 500. Winch starts focusing the selected window as soon as you confirm, while the panel fades out. The panel appears and disappears instantly by default, with `-fade 0`, or when macOS Reduce Motion is on.
- Visible windows on active Spaces come first, followed by visible windows on other Spaces and then minimized windows and windows from hidden apps. Within each group, Winch puts the focused window first, then recently focused windows, then the remaining windows in macOS front-to-back order. In `-app` mode, Winch keeps the highest-ranked window per app. Winch stores up to 32 recent window identities in login-session shared memory.
- If Accessibility access is missing, the switcher asks macOS to prompt for it. Run the switcher again after granting access.
- `-style=thumbnails` is the default. `-style=icons` shows a compact icon grid and `-style=list` shows a single-column list. Both compact styles skip preview capture.
- Cached thumbnails are visible when the picker opens. If you increase the thumbnail size, a higher-resolution capture can replace a smaller cached preview. Cards without a preview show the app icon. Fresh previews that are ready by 150 ms fade in together, and late previews can replace the app icon when selected. Winch continues capturing visible windows while the picker is open and prioritizes cards without a preview. The login-session shared-memory cache holds up to 64 compressed previews for 30 minutes.
- If Screen Recording permission is missing, the thumbnail style opens as an icon grid and asks macOS for access after it closes, once per login. Run `winch-switch -request-preview-access` to request it again, or use `-no-previews` for the compact grid of labeled cards.

In a [winch-hotkey config](docs/winch-hotkey.md#configuration), use one of these bindings. The Command–Tab example includes windows on every desktop.

```text
cmd - 0x30 : ~/.local/bin/winch-switch -desktop=all -hold=cmd
alt - tab : ~/.local/bin/winch-switch -hold=option
```

Hold the modifier and tap Tab again to cycle. Release the modifier to focus the highlighted window. The binding must consume each press, including Command–Tab, which macOS also uses for its app switcher.

### Switch desktops instantly

Jump to the next, previous, or numbered macOS Space on the display under the pointer. The destination can be empty.

```sh
winch desktop left
winch desktop right
winch desktop 1
```

Left and right stop at the ends. Numbers are one-based positions from left to right on that display, including full-screen Spaces. Numbered shortcuts follow the current Mission Control order. If macOS rearranges Spaces based on recent use, their numbers can change. [Apple’s Spaces guide](https://support.apple.com/guide/mac-help/work-in-multiple-spaces-mh14112/mac)

Winch sends a completed swipe directly to the Dock for a near-instant transition, then checks that macOS reached the requested desktop. The window picker’s `-desktop=all` mode uses the same gesture. Overlapping commands wait for the in-progress switch before choosing their destination, so two quick presses in the same direction can move two desktops.

### Move the focused window

Shift the focused window by a set distance, to a display edge, or to the center of its display.

```sh
winch move left -step 10
winch move down -step 25
winch move right
winch move right -step 40 -force
winch move center
winch move edge right
winch summon
```

- `move center` centers the window in its display’s usable area and keeps its current size.
- `move edge left|right|up|down` aligns the window with the corresponding edge of its display’s usable area. It keeps its size and its position along the other axis. Use `winch undo` to restore the previous position.
- `summon` moves the focused window so its center is under the pointer, keeping its current size. macOS or the app may adjust the position near a display edge.
- For directional moves, `-step` sets how far the window moves.
- Movement stops at the current display's usable edge. Use `-force` to move past it where macOS and the app allow.

### Resize the focused window

Increase or decrease the width or height of the focused window.

```sh
winch increase horizontal -step 10
winch decrease vertical -step 20
winch increase vertical
winch increase horizontal -step 40 -anchor topLeft
winch decrease vertical -anchor bottom
```

- `-step` sets the total size change along the chosen axis. For example, decreasing vertically by 20 points moves the top and bottom edges inward by 10 points each.
- By default, growth goes to both edges equally while there is room. Once one edge reaches the usable display boundary, the opposite edge takes the remaining growth.
- Use `-anchor` to hold a corner, edge midpoint, or the center fixed. Available anchors are `topLeft`, `top`, `topRight`, `left`, `center`, `right`, `bottomLeft`, `bottom`, and `bottomRight`.
- With an anchor, growth stops when a moving edge reaches the usable display boundary. For example, increasing width with `topLeft` moves only the right edge, while decreasing height with `bottom` moves only the top edge.
- An app may round the change to its supported sizes.

### Snap the focused window

Fit the focused window to a region of its current display's usable area.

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

- Left, center, and right use the full height and snap to half width without `-cycle`. Corners use a quarter of the display. Fill uses the entire usable area.
- On `left`, `center`, and `right`, repeat a command with `-cycle` to step through widths `⅓ → ½ → ⅔ → ¾ → ¼`. Use `-cycle thirds` for `½ → ⅔ → ⅓` or `-cycle fourths` for `½ → ¾ → ¼`. Winch remembers the last requested step if the app limits the width. When starting a cycle, Winch uses the current frame to find a matching step or starts at the preset’s first width.
- `-gap` sets the spacing in whole screen points. A gap of 12 leaves 12 points between adjacent tiles that use the same gap and along the usable left, right, and bottom edges. Windows snap flush to the usable top edge. The default is 0.
- An app may constrain the size or position it accepts.

### Undo a window change

Restore the frame from before the most recent Winch move, summon, resize, or snap on the focused window. Repeating the command steps back through that window's history.

```sh
winch undo
```

Winch keeps the last 50 frame changes across windows and the previous focus target in shared memory for the current macOS login session. Each command can access that history without a background helper. A new login starts with empty history, and macOS releases the memory at reboot. Winch matches windows by macOS window ID, process ID, and app launch time.

## Global hotkeys

Inspired by skhd’s simple approach to global shortcuts, `winch-hotkey` binds keys to shell commands and uses a skhd-compatible config format for ordinary bindings. [Setup guide](docs/winch-hotkey.md) · [Example config](docs/examples/hotkeys.conf)

Already using skhd? Both `winch` and `winch-switch` work with skhd and other hotkey runners that launch shell commands. [skhd compatibility and example bindings](docs/winch-hotkey.md#skhd-compatibility)

## Development checks

```sh
make lint
make test
make build
```

`make lint` checks Swift sources and tests using the toolchain's formatter. Run `make format` to apply the repository style.

The tests cover directional edge ordering, enclosing windows, stack cycling, pointer fallback, window move, resize, and snap geometry, and shared-memory history without requiring Accessibility permissions.

## License

[MIT License](LICENSE)
