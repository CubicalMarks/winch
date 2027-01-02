# Working on Winch

- After editing README.md, docs/winch-hotkey.md, docs/examples, or LICENSE, run `make site-docs` with Node.js and npm installed. Include the refreshed static site files in the same change.

- Run `make lint`, `make test`, and `make build` before handing off Swift changes. Use `make format` to apply the Swift style.
- Keep window geometry and ranking testable without Accessibility permissions. Add regression cases for geometry changes. Check mirrored directions when changing directional behavior.
- During review, name behavior thresholds near their use when the purpose, units or relationship is unclear. Keep obvious arithmetic inline and share constants only when the values must change together.
- Use macOS screen points for geometry. Keep Accessibility reads and writes in `WindowSystem` and command parsing in `Commands`.
- Report live Accessibility verification separately from unit tests. Update the README and CLI usage when adding or changing commands.
