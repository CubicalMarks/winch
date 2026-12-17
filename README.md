<p align="center">
  <img src="docs/assets/winch-terminal-hauler.png" width="640" alt="A pixel-art winch hauls a tilted green terminal window into alignment">
</p>

<h1 align="center">winch</h1>

<p align="center">Focus, move, resize, and snap macOS windows from the command line. Switch between windows across Spaces with a keyboard-driven visual picker.</p>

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

Run `make install` again after updating the source.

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
```

- Tab and Shift-Tab cycle, the arrow keys move through the grid, Return focuses the selection, and Escape dismisses the picker. You can also click a card.
- Without `-hold`, repeated launches are ignored. Use Tab or the arrow keys to navigate.
- `-app` shows one window per app. `-desktop=current` is the default and shows windows from the active Spaces on all displays. `-desktop=screen` limits the list to the active Space on the display where the picker opens. Both include windows from hidden apps on the selected Spaces. Selecting a hidden window unhides its app.
- `-desktop=all` adds windows on inactive macOS Spaces and switches to the destination Space when you select one. This mode uses private macOS Spaces APIs. An inactive window may show only its app name until macOS provides a window title or preview.
- The picker includes minimized windows. Selecting one restores it from the Dock and focuses it.
- `-thumbnail-size` sets the maximum thumbnail width in screen points, from 128 to 640. The default is 280. Previews keep their window’s proportions. The picker balances centered rows and uses a shorter arrangement when that avoids scrolling.
- `-fade` fades the panel in and out over 250 ms each way. Use `-fade 180` for a custom duration in milliseconds, from 0 to 500. Winch starts focusing the selected window as soon as you confirm, while the panel fades out. The panel appears and disappears instantly by default, with `-fade 0`, or when macOS Reduce Motion is on.
- Visible windows on active Spaces come first, followed by visible windows on other Spaces and then minimized windows and windows from hidden apps. Within each group, Winch puts the focused window first, then recently focused windows, then the remaining windows in macOS front-to-back order. In `-app` mode, Winch keeps the highest-ranked window per app. Winch stores up to 32 recent window identities in login-session shared memory.
- If Accessibility access is missing, the switcher asks macOS to prompt for it. Run the switcher again after granting access.
- Previews are on by default. Cached previews are visible when the picker opens. If you increase the thumbnail size, a higher-resolution capture can replace a smaller cached preview. Fresh previews that are ready by 150 ms fade in together, and late previews stay as placeholders until selected. Winch continues capturing visible windows while the picker is open and prioritizes cards without a preview. The login-session shared-memory cache holds up to 64 compressed previews for 30 minutes.
- If Screen Recording permission is missing, the picker shows icons and titles and asks macOS for access after it closes, once per login. Run `winch-switch -request-preview-access` to request it again, or use `-no-previews` for the icons-and-titles picker.

For `winch-hotkey` or skhd, use one of these bindings. The Command–Tab example includes windows on every desktop.

```skhd
cmd - 0x30 : ~/.local/bin/winch-switch -desktop=all -hold=cmd
alt - tab : ~/.local/bin/winch-switch -hold=option
```

Hold the modifier and tap Tab again to cycle. Release the modifier to focus the highlighted window. The binding must consume each press, including Command–Tab, which macOS also uses for its app switcher.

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

`winch-hotkey` listens for global shortcuts in the current macOS login session. Each binding runs one shell command. The listener stays resident, and the window commands and picker run on demand.

Create `$XDG_CONFIG_HOME/winch/hotkeys.conf`, using `~/.config/winch/hotkeys.conf` when `XDG_CONFIG_HOME` is unset or empty. The listener uses the first readable file, starting with the user config and then searching `XDG_CONFIG_DIRS` in order. The system default is `/etc/xdg`. Relative XDG paths are ignored. [XDG Base Directory Specification](https://specifications.freedesktop.org/basedir/latest/)

```text
# Directional focus and a hold-to-cycle switcher
alt - h : winch focus left
alt - j : winch focus down
alt - k : winch focus up
alt - l : winch focus right
alt - tab : winch-switch -hold=option

# Any shell command works
ctrl + alt - t : open -a Terminal
```

Check the file, then start the listener from your desktop session. If the listener needs Accessibility or Input Monitoring access, it asks macOS to prompt for it. Run the listener again after granting access.

```sh
winch-hotkey -check
winch-hotkey
```

Use `-config PATH` to select a file explicitly and `-help` for usage. Stop the foreground listener with Control–C, and restart it after editing the config.

- Copy ordinary skhd bindings of the form `modifier + modifier - key : command`, including hexadecimal keycodes such as `0x30`. A key by itself binds it without modifiers. Use `cmd`, `alt`, `ctrl`, or `shift`. Standard key names include letters, digits, arrows, function keys, `tab`, `space`, and `return`. Letters and digits use physical ANSI key positions. skhd modes, per-app bindings, and directives are outside this syntax.
- Each fresh matched press is consumed and starts one command, including when you tap Tab repeatedly with Option held. Holding a key does not repeat the command. Config errors include the file and line number.
- Commands run asynchronously with `/bin/sh -c`, inherit the listener's environment and working directory, and get empty stdin. Keep `winch` and `winch-switch` on the listener's `PATH` or use absolute executable paths.

### Start at login with launchd

From your logged-in macOS desktop, run the following command after creating your hotkey config.

```sh
make install-agent
```

This installs the binaries and loads a per-user LaunchAgent that starts `winch-hotkey` at login. The installer uses the [example plist](docs/examples/io.github.cubicalmarks.winch-hotkey.plist) to set the executable, `PATH`, and XDG paths. It writes errors to `$XDG_STATE_HOME/winch/hotkey.log` (default `~/.local/state/winch/hotkey.log`). Use `PREFIX=/path/to/prefix` for a custom binary location. Rerunning the target preserves the existing plist and restarts the agent when the binary path matches. [Apple's LaunchAgent guide](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/CreatingLaunchdJobs.html)

If the listener exits, check `StandardErrorPath` for the reason. After granting permissions or editing the hotkey config, restart the loaded agent.

```sh
launchctl kickstart -k "gui/$(id -u)/io.github.cubicalmarks.winch-hotkey"
```

To stop and unload the agent, run `launchctl bootout "gui/$(id -u)/io.github.cubicalmarks.winch-hotkey"`. If you edit the plist itself, unload the agent and run `make install-agent` again to load the edited file.

### Using skhd

Add these bindings to your skhd config, usually `~/.config/skhd/skhdrc`. Give `skhd` Accessibility access in **System Settings → Privacy & Security → Accessibility**. If you installed Winch elsewhere, replace `~/.local/bin/winch` with the full path to your binary. [skhd setup and configuration](https://github.com/asmvik/skhd#readme)

```text
shift + cmd - left    : ~/.local/bin/winch focus left
shift + cmd - right   : ~/.local/bin/winch focus right
shift + cmd - up      : ~/.local/bin/winch focus up
shift + cmd - down    : ~/.local/bin/winch focus down

ctrl + alt - left     : ~/.local/bin/winch snap left -cycle -gap 8
ctrl + alt - space    : ~/.local/bin/winch snap center -cycle -gap 8
ctrl + alt - right    : ~/.local/bin/winch snap right -cycle -gap 8
ctrl + alt - return   : ~/.local/bin/winch snap fill
ctrl + alt - backspace : ~/.local/bin/winch undo
```

Press a left, center, or right snap shortcut again to cycle widths. If skhd has not picked up your changes, run `skhd --reload`.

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
