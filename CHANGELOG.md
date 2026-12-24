# Changelog

## Unreleased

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
