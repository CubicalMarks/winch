# Preparing a Winch release

Run `make test-release` on macOS 26 with Xcode 26 and Swift 6.2 or later.
It builds for Apple Silicon, packages the tools and pipes the generated installer
into `sh` with a temporary home directory. A local substitute for curl checks
the requested release URL and supplies the ZIP. No GitHub credentials or release
are needed.

Use `make release` to package without the installation tests. Both targets write
to `build/release/`.

- `winch-macos-arm64.zip` contains the three ad-hoc signed executables for arm64 only.
- `SHA256SUMS` records the ZIP digest. Run `shasum -a 256 -c SHA256SUMS` from that directory to verify it.
- `install.sh` embeds the digest and downloads the ZIP for the exact tag from CubicalMarks/winch.

The default tag is `v0.0.0-local`. To rehearse a particular version, run
`make test-release RELEASE_TAG=v0.1.0`. Neither target creates tags or uploads files.
Running the generated installer directly requires the corresponding release to be public.

## GitHub Actions

Pushing a tag like `v0.1.0` triggers the release workflow. The macOS job checks
lint, site docs, tests and packaging. A separate job with write access creates a
**draft** with the three assets. Publication is manual.

The ZIP checksum detects corruption. Anyone who can replace the installer can
also replace the embedded checksum. Developer ID signing and notarization are
still pending.

Once a release is public and marked latest, its installer will be available via
`https://github.com/CubicalMarks/winch/releases/latest/download/install.sh`.
Rerunning it updates the three tools in `~/.local/bin`. It leaves shell profiles,
hotkey configuration and LaunchAgents alone. Restart any running hotkey listener
to use the updated binary.
