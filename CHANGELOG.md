# Changelog

## Unreleased

## 0.1.0 - 2026-12-19

### Added

- Focus, move and resize windows from the command line. Undo window changes or toggle Zen to clear the current Space.
- Snap windows to columns, corners or the full display. Use `winch snap up` and `winch snap down` to keep the current column, or add `-fill` for full width. With `-cycle`, widths start at ⅓ and heights at ½.
- Move between Spaces with `winch desktop prev` and `winch desktop next`. Both exit silently when there’s no adjacent Space. Jump directly to a numbered Space with `winch desktop 2`.
- Search windows across Spaces by app or title with `winch-switch`.
- Bind global shortcuts to shell commands with `winch-hotkey` and reload them without logging out. The login agent restarts automatically and waits for missing permissions or a corrected config.
- Keep readable undo and focus history when Winch encounters unfamiliar entries.
- Install Winch.app from a disk image or Terminal on Apple Silicon Macs running macOS 26 or later. Guided setup offers command links, starter shortcuts and login startup.
- Check the installed version of any of the three tools with `-version`.
