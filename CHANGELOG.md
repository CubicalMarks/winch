# Changelog

## Unreleased

## 0.6.2 - 2027-01-02

### Added

- Search app names and window titles with `winch list TEXT` or `winch find TEXT`. Choose `-exact`, `-regex` or `-fuzzy` for all text filters. Fuzzy searches return every match, best first.

### Changed

- **Script compatibility** — `-app` now matches case-insensitive substrings. Use `-exact -app Safari` for a full name, or `-regex -app '^Safari$' -title GitHub` to keep a partial title match.
- `winch-switch -desktop=all` now refreshes previews on inactive Spaces when they’re at least two seconds old. Window order still follows recent focus across Spaces.
- Snapping a window to the opposite side clears its previous split on that axis. If the window that set the last opposite split closes, new smart snaps start at ½. Hidden and minimized windows still count.

### Fixed

- On macOS 27 and later, `winch desktop` no longer briefly flashes the previous or an intermediate Space during a switch.

## 0.6.1 - 2026-12-31

### Added

- Use `winch focus last -visible` to return to the previous window across displays without switching Spaces.

### Changed

- Smart snaps remember the last split in each direction per Space and display without a timeout. Older splits can still drop out of history.
- `winch-switch -desktop=all` now ranks windows by recent focus across Spaces, so you can switch straight back to a window on another Space. Hidden and minimized windows still come last.

## 0.6.0 - 2026-12-30

### Added

- Use the [menu bar hook](docs/winch-hotkey.md#menu-bar) to edit, reload or pause shortcuts, open Winch setup or quit until next login. First-time setup shows the hook when you start shortcuts. Upgrades keep your preference.
- **Track Window Focus** includes clicks and macOS app switches in the history used by `focus last`, `swap last` and the switcher. First-time setup enables it by default. Toggle it in the hook menu, run `winch-hotkey -track-focus on|off` or set `track-focus` in `winch.conf`.
- Show or hide the hook with `winch-hotkey -menu show` or `-menu hide`. Use `winch-hotkey -pause` and `-resume` even when the hook is hidden.
- Choose **Swap**, **Edit aliases** or **Focus alias** in the shortcut editor.
- Click the version in the hook menu or choose **About Winch** in the shortcut editor to open documentation, review release notes or install updates in a native dialog. Winch only checks when you ask.
- Enable [zsh completion](README.md#zsh-completion) during setup for `winch`, `winch-hotkey` and `winch-switch`. Tab also completes window aliases.
- Check another shortcut file with `winch-hotkey -check PATH`.
- Use `make dev` for a local debug build.

### Changed

- `-smooth` now defaults to 100 ms and targets the starting display’s maximum refresh rate.
- The [starter shortcuts](README.md#shortcut-cheat-sheet) now snap with Control–Option–Arrows and move with Control–Option–Command–Arrows. Use U/I/J/K with Control–Option for corners and Control–Option–Command–Return to summon a window. Five desktop shortcuts are available but disabled by default. Upgrades preserve existing bindings.
- On **macOS 27.3 and later**, `winch move desktop` no longer needs a clear title bar. On a single display or with shared Spaces, longer moves and undo can jump across full-screen Spaces using **Switch to Desktop N**. Winch can temporarily enable default shortcuts. Disabled custom shortcuts stay off.
- `winch-hotkey -reload` and **Save & Reload** now confirm when the running listener applies your shortcuts. Invalid bindings leave the previous shortcuts active. Use `winch-hotkey -restart` for a full restart.
- In the shortcut editor, click once to select a shortcut and double-click to edit it.

### Fixed

- The disk image landscape fills the Finder window with or without the path and status bars.
- The hook menu keeps the play icon beside **Resume Shortcuts** on macOS 27.

## 0.5.0 - 2026-12-29

### Added

- Use `winch swap left|right|up|down` to exchange positions and sizes with the window directional focus would select. Use `winch swap last` for the most recent other window still on screen. Both keep focus and support `-smooth`.
- Undo a swap from either window to restore both. If the other window is unavailable or either window has changed since, only the requested window steps back.
- Install a signed local build with [`make install-app`](developer/building.md#test-the-app-bundle-locally). It verifies the app and reloads active shortcuts without changing your bindings or login preferences.

### Changed

- Command options now require a single dash. Update scripts and shortcuts that use `--step`, `--force`, `--anchor`, `--cycle`, `--smart`, `--gap` or any double-dash switcher option. For example, change `winch-switch --hold=cmd` to `winch-switch -hold=cmd`.
- All three tools accept `--help` and now also `--version`.
- On **macOS 27.3 and later**, `winch move desktop` works only on the focused window. Keep Control–Left and Control–Right enabled in Mission Control. Winch needs a clear title bar. Numbered moves cannot cross full-screen Spaces.
- `winch list`, `find` and `inspect` read windows from several apps in parallel. See the [performance guide](docs/performance.md) to run the benchmarks locally.

### Fixed

- Restored shortcut setup and Space switching on macOS 27. Winch.app now points you to the right permission settings and checks that shortcuts are active.
- Space commands stop waiting after two seconds if a previous transition is stuck.
- The terminal installer and in-app updater prevent simultaneous replacements and restore the previous app if setup fails or you cancel during replacement.
- Winch checks ownership and permissions before reading shared session data.
- Winch no longer assumes a window closed when its app doesn’t support listing windows.

## 0.4.0 - 2026-12-27

### Added

- Give a window a name with `winch alias editor` and return to it with `winch focus -alias editor`, even after its title or Space changes. Use `-alias NAME` wherever you use `-id ID`. Run `winch alias` to list aliases or `winch unalias editor` to remove one. Aliases last for the current login session.
- Bind `winch alias -prompt` to a shortcut to edit the focused window’s aliases. If a name belongs to another window, press Return again to confirm reassignment.
- In `winch-switch`, aliases appear on window cards and are searchable alongside app names and window titles. While holding the switcher shortcut, press **A** to edit the selected window’s aliases without switching to it, or **S** to search.
- Print the focused window’s ID with `winch id` or a named window’s ID with `winch id editor`. The existing `winch focused` command still works.
- Read or set a window’s position and size with `winch geometry`. Use points or percentages of the usable display area. For example, `winch geometry -right 20 -bottom 20 -w 800 -h 600` places an 800 × 600 window 20 points from the bottom and right edges. Undo the whole change in one step.
- List displays and Spaces, including empty ones, with `winch displays` and `winch desktops`. Both commands and `winch geometry` support tab-separated output, `-header` and `-json`.
- Move a window to a numbered display with `winch move display 2` or switch Spaces on a specific display with `winch desktop 3 -display 2`.

### Changed

- In `winch-switch`, **M** and **H** keep the same card selected. Press the key again to reverse the action. Releasing the modifier leaves minimized windows and hidden apps alone.

## 0.3.0 - 2026-12-24

### Added

- Choose **Edit shortcuts** in `winch-manage` or run `winch-hotkey -edit` to record shortcuts, preview snap positions and bind Winch actions or shell commands. Reopening the same config brings its editor forward. Use `winch-hotkey -edit-cli` to edit the same file in `$EDITOR`.
- Pair windows with `-smart`. Snap one window to the left two thirds and `winch snap right -smart` gives the next window the remaining third. This also works vertically.
- Use `close`, `minimize`, `restore`, `raise` and `fullscreen` on the focused window or on window IDs from `winch find`. The new `hide`, `unhide` and `quit` commands act on the whole app.
- In `winch-switch`, press **M** to minimize or restore a window, **H** to hide or show an app, **W** to close a window or **Q** to quit an app. Use `-reverse` to cycle backwards.

### Changed

- Directional focus takes stacking order into account. Keep pressing toward an edge to cycle through overlapping windows in a stable order. `winch focus last` skips minimized windows and hidden apps until they return.
- Fresh snap cycles start at half size. Moving or resizing a window resets its cycle.
- Use `grow` and `shrink` to resize windows. When one edge reaches the screen boundary, growth continues on the opposite side. Existing `increase` and `decrease` commands still work.
- The switcher refreshes previews in the background and prioritizes the window you were using.
- The starter shortcuts use **Shift–Command–Tab** and **Shift–Option–Tab** for reverse switching and **Control–Command–Return** for `winch focus last`. **Upgrades preserve your existing shortcuts.**

## 0.2.0 - 2026-12-21

### Added

- Find windows by app, title, display or Space with `winch list` and `winch find`. Add `-desktop all` to search across Spaces. Use `winch focused` for the current window’s ID and `winch inspect -json` for details.
- Pipe window IDs between commands or target a window with `-id`. For example, `winch find -app Safari | winch move desktop 2` sends matching windows to desktop 2 without switching Spaces. An empty pipe leaves windows untouched.
- Use `winch find` in shell scripts. It exits with 0 for matches, 1 for no matches and 2 for an error.
- Add `-smooth` to animate a move, snap, resize, summon or undo over 80 ms. Set a duration with `-smooth 150`. Winch respects Reduce Motion and skips animations on held-key repeats from `winch-hotkey`.
- Try shortcuts with `winch-hotkey -watch` and copy the binding into your config. Use `-watch-cli` to stay in the terminal. Both modes intercept shortcuts while focused.
- Check for updates in Winch.app or open the same menu from Terminal with `winch-manage`. Winch checks only when you ask. Development builds also offer updates when the stable release has a higher version number.
- Run `man winch` for the full command reference or use `winch find -help` for help with a single command.

### Changed

- `winch-switch` opens faster, uses the macOS accent color and shows desktop numbers on windows from other Spaces.
- `winch focus last` shares history with the switcher and follows windows across Spaces. It skips closed windows and keeps temporarily unavailable ones for retry.
- The starter shortcuts bind Shift–Command–Tab to `winch focus last` and animate snapping, centering, filling and undo. Updates preserve your existing shortcuts. To add the new binding, put `shift + cmd - tab : winch focus last` in your config and reload it.
- The hotkey listener checks its log at startup and hourly, clearing it if it exceeds 128 KiB.

## 0.1.0 - 2026-12-20

### Added

- Focus, move and resize windows from the command line. Undo window changes or toggle Zen to clear the current Space. Closing a window while Zen is active no longer blocks restoration when Accessibility returns an incomplete window list.
- Snap windows to columns, corners or the full display. Use `winch snap up` and `winch snap down` to keep the current column, or add `-fill` for full width. With `-cycle`, widths start at ⅓ and heights at ½.
- Move between Spaces with `winch desktop prev` and `winch desktop next`. Both exit silently when there’s no adjacent Space. Jump directly to a numbered Space with `winch desktop 2`.
- Return to the previous Space with `winch desktop last`. Winch tracks its own Space changes separately for each display during the login session.
- Move the focused window to the previous, next or a numbered Space with `winch move desktop prev`, `winch move desktop next` or `winch move desktop 3`. Winch follows the window and keeps it focused. Use `winch undo` to follow it back, even if the original Space has been renumbered.
- Move a window between displays with `winch move display left`, `right`, `up` or `down`. Winch scales its position and size to fit the destination display proportionally.
- With Screen Recording access, Winch uses brief snapshots to reduce flicker during Space moves and Zen restores. Both work without that permission.
- Search windows across Spaces by app or title with `winch-switch`. The switcher reuses recent thumbnails for five minutes, prioritizes missing previews and refreshes stale or temporary previews when you return.
- Bind global shortcuts to shell commands with `winch-hotkey` and reload them without logging out. The login agent restarts automatically and waits for missing permissions or a corrected config. Winch timestamps diagnostics in the hotkey log.
- Keep readable undo and focus history when Winch encounters unfamiliar entries.
- Install Winch.app from a disk image or Terminal on Apple Silicon Macs running macOS 26 or later. Guided setup offers command links, starter shortcuts and login startup.
- Check the installed version of any of the three tools with `-version`.
