# Changelog

## Unreleased

### Added

- Keep the current column and snap to the top or bottom half with `winch snap up` and `winch snap down`. Add `-fill` for full width or `-cycle` to cycle heights starting at ½. You can combine both options.

### Fixed

- Unrecognized window history entries no longer block commands. Winch keeps the entries it can read.
- `winch desktop prev` and `next` now exit successfully without logging an error when there’s no adjacent Space.

## 0.1.0 - 2026-12-18

### Added

- Focus, move, resize and snap windows from the command line. Undo a window change or toggle Zen to clear the current Space.
- Switch between Spaces and search windows by app or title with `winch-switch`.
- Bind global shortcuts to shell commands with `winch-hotkey` and reload them without logging out.
- Install Winch.app from a disk image or Terminal on Apple Silicon Macs running macOS 26 or later. Guided setup offers command links, starter shortcuts and login startup.
- Check the installed version of any of the three tools with `-version`.
