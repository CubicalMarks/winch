# Working on Winch

- Run `make lint`, `make test`, and `make build` before handing off Swift changes. Use `make format` to apply the Swift style.
- Keep window geometry and ranking testable without Accessibility permissions. Add regression cases for geometry changes. Check mirrored directions when changing directional behavior.
- Use macOS screen points for geometry. Keep Accessibility reads and writes in `WindowSystem` and command parsing in `Commands`.
- Report live Accessibility verification separately from unit tests. Update the README and CLI usage when adding or changing commands.
