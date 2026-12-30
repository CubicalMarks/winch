# Build Winch from source

Winch runs on **macOS 26 or later**. Build with Swift 6.2+ and the macOS 26 SDK from Xcode 26 or its Command Line Tools.

For implementation details on shared memory, locks, native APIs, shortcut files and installer rollback, see [Lifecycle notes](lifecycle.md).

From the project directory, install `winch`, `winch-switch` and `winch-hotkey` in `~/.local/bin`.

```sh
make install
```

- **Custom location** — `make install PREFIX=/path/to/prefix` installs in the prefix’s `bin` directory.
- **Zsh** — `make install` updates its own [completion](../README.md#zsh-completion) and keeps existing third-party files and links.
- **Build only** — Use `make dev` for incremental debug builds and run `.build/debug/winch` directly. Use `make build` for optimized binaries. Remove SwiftPM artifacts with `make clean`.
- **Updates** — rerun `make install`. A [consistent signing identity](#sign-local-builds) helps macOS recognize rebuilt binaries.

## Test the app bundle locally

If your shortcuts run from `/Applications/Winch.app`, use this target to update the app and its tools together. It replaces that copy, including a published release.

```sh
make install-app
```

Set `CODESIGN_IDENTITY` to a [signing identity](#sign-local-builds) in your keychain, or configure it once with `git config --local winch.signingIdentity "Apple Development: Your Name (TEAMID)"`. The environment variable takes precedence.

The target builds with release optimizations, keeps the development version and Git revision, and signs and verifies the bundle locally. It skips publishing and notarization. It links the four commands, manual and zsh completion file under `~/.local`. Resolve conflicting files or links yourself and rerun the target.

For a loaded login agent, Winch validates the bindings, requests a restart and checks for active shortcuts. A failed replacement or reload restores the previous app. An unloaded agent stays unloaded. The target leaves your shortcut config and login preferences alone and prints the installed revision and listener status.

## Development checks

```sh
make lint
make test
make build
```

- **Formatting** — `make lint` checks Swift sources and tests with the toolchain formatter. `make format` applies the repository style.
- **Tests** — The suite covers directional edge order, enclosing windows, stack cycling, pointer fallback, move, resize and snap geometry, and shared-memory history without Accessibility access.
- **Switcher** — From a logged-in macOS desktop, `make test-switcher` tests concurrent background launches, cycling and dismissal using sample cards and a separate lock. It runs invisibly without Accessibility or Screen Recording access. Use `WINCH_SWITCHER_TEST_VISIBLE=1 make test-switcher` to exercise the visible panel and real keyboard focus.

## Start at login with launchd

From your logged-in macOS desktop, run the following command after [creating your hotkey config](../docs/winch-hotkey.md#configuration).

```sh
make install-agent
```

This installs the binaries and loads a per-user LaunchAgent that starts `winch-hotkey` at login. The installer uses the [example plist](../docs/examples/io.github.cubicalmarks.winch-hotkey.plist) to set the executable, `PATH`, and XDG paths. It writes errors to `$XDG_STATE_HOME/winch/hotkey.log` (default `~/.local/state/winch/hotkey.log`). Use `PREFIX=/path/to/prefix` for a custom binary location. The installer checks the config with the agent’s arguments and XDG settings before loading it. Rerunning the target preserves the existing plist and reloads the agent after validation. [Apple's LaunchAgent guide](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/CreatingLaunchdJobs.html)

If the listener exits, check `StandardErrorPath` for the reason. After granting permissions, restart the loaded agent.

```sh
winch-hotkey -restart
```

To stop and unload the agent, run `launchctl bootout "gui/$(id -u)/io.github.cubicalmarks.winch-hotkey"`. After changing the config or plist, run `make install-agent` again to validate and reload the agent.

## Sign local builds

The Command Line Tools are enough to build and install Winch when they meet the project’s Swift and macOS SDK requirements. SwiftPM supplies an ad-hoc signature by default. That signature identifies a particular build, so replacing an executable can invalidate its Accessibility or Screen Recording approval. A consistent signing identity lets macOS recognize the updated executable. [Command Line Tools](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools) · [Code-signing requirements](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements/)

The installer uses macOS’s `codesign` with an identity in your keychain. You can create an Apple Development identity in Xcode, or create a certificate signing request in Keychain Access and issue the certificate through your Apple Developer account. Import the resulting certificate into the keychain that holds its private key. Apple documents which intermediate certificates to install for command-line signing if the certificate chain is incomplete. [Manual certificate signing request](https://developer.apple.com/help/account/certificates/create-a-certificate-signing-request/) · [Code-signing certificates](https://developer.apple.com/documentation/technotes/tn3161-inside-code-signing-certificates/)

Find the identity’s name or hash with `security find-identity -v -p codesigning`, then pass it to the installer.

```sh
make install-agent CODESIGN_IDENTITY="Apple Development: Your Name (TEAMID)"
```

Use the same `CODESIGN_IDENTITY` with `make install` when installing without the agent. Grant permissions again when you first switch from an ad-hoc build to the new signing identity.

For a local-only identity, Keychain Access can create a self-signed **Code Signing** certificate. macOS permission continuity for Winch with that type of certificate still needs verification. [Keychain Access certificate setup](https://support.apple.com/guide/keychain-access/kyca8916/mac)
