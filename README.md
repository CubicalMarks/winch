# window-focus

A small macOS command-line tool for switching focus between visible windows and moving or resizing the focused window.

## Build and install

The executable requires macOS 26 or later. To build it, use Swift 6.2 or later and the macOS 26 SDK, available with Xcode 26 or its Command Line Tools.

Run `make install` from the project directory to build the release executable and install it at `~/.local/bin/window-focus`.

```sh
make install
```

Use `make build` to build without installing. To install somewhere else, pass `PREFIX=/path/to/prefix` to `make install`. The executable goes in the prefix's `bin` directory.

If `~/.local/bin` is missing from your `PATH`, add this line to `~/.zshrc` and open a new terminal.

```sh
export PATH="$HOME/.local/bin:$PATH"
```

Run `make install` again after updating the source.

## Use

```sh
window-focus left
window-focus right
window-focus up
window-focus down
```

Each command moves focus in order of a specific window edge. It tries forward windows on the current display first. At the end, it can cross to a display in the requested direction before trying enclosing windows or cycling back through the current stack. A window spanning displays belongs to the one containing the largest part of it. With no focused window, the pointer determines the starting display.

| Command | Edge | Order |
| --- | --- | --- |
| `window-focus right` | Left | Left to right |
| `window-focus left` | Right | Right to left |
| `window-focus down` | Top | Top to bottom |
| `window-focus up` | Bottom | Bottom to top |

Left and Right prefer windows beside the focused one. A window counts as beside it when they overlap vertically by at least half the shorter window's height. Edge order applies within the aligned and offset candidates.

Windows that share an edge keep a consistent order as focus changes. At the end of the edge order, focus can move to a window that encloses the current one and extends farther in the requested direction.

Windows are in the same stack when they overlap by at least 90% of the larger window's area. Focus advances through the remaining windows in a stack before entering a smaller window inside it. When returning from that smaller window, focus enters the enclosing stack in edge order. With no directional or enclosing candidate, focus can cycle within the current stack.

The command needs Accessibility access to focus, move, or resize windows. If it prints `Accessibility permission required.`, go to **System Settings → Privacy & Security → Accessibility** and enable access for the app launching it, such as your terminal or hotkey runner. [Apple's Accessibility settings guide](https://support.apple.com/guide/mac-help/allow-accessibility-apps-to-access-your-mac-mh43185/mac)

For keyboard shortcuts, use the absolute path to the installed executable under `~/.local/bin` and pass the arguments for the command you want to run.

### Move the focused window

```sh
window-focus move left -step 10
window-focus move down -step 25
window-focus move right
window-focus move right -step 40 -force
```

Use `left`, `right`, `up`, or `down`. The step defaults to 10 screen points. Movement stops at the usable edge of the display containing most of the window. Use `-force` to allow the window to move past it, subject to macOS and app restrictions.

### Resize the focused window

```sh
window-focus increase horizontal -step 10
window-focus decrease vertical -step 20
window-focus increase vertical
```

The step is the total size change in screen points, split equally between the two edges along the chosen axis. For example, decreasing vertically by 20 points moves the top and bottom edges inward by 10 points each. The default is 10 points.

If one edge runs out of space, the remaining growth goes to the opposite edge, up to the usable bounds of the display containing most of the window. An app may round the change to its supported sizes.

## Test

```sh
make test
```

The tests cover directional edge ordering, enclosing windows, stack cycling, pointer fallback, and window movement and resize geometry without requiring Accessibility permissions.

## License

[MIT License](LICENSE)
