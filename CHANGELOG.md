# Changelog

## Unreleased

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
