# winch-hotkey

`winch-hotkey` is a macOS global shortcut listener. Each binding runs a shell command, so you can use it to start apps, run scripts, or call [Winch’s window commands](../README.md#use). Run `make install` from the repository root to install the executable in `~/.local/bin`.

## Configuration

Create `$XDG_CONFIG_HOME/winch/hotkeys.conf`, using `~/.config/winch/hotkeys.conf` when `XDG_CONFIG_HOME` is unset or empty. The listener uses the first readable file, starting with the user config and then searching `XDG_CONFIG_DIRS` in order. The system default is `/etc/xdg`. Relative XDG paths are ignored. [XDG Base Directory Specification](https://specifications.freedesktop.org/basedir/latest/)

The [example config](examples/hotkeys.conf) groups arrow shortcuts by modifier pair. Shift–Command focuses windows, Shift–Option moves them, Shift–Control resizes them, and Control–Option snaps them. It replaces the macOS Command–Tab app switcher with window switching across Spaces and includes an optional Option–Tab binding for active Spaces, plus Zen and app shortcuts. Copy it into your user config directory and edit the bindings to suit your keyboard.

```sh
config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/winch"
mkdir -p "$config_dir"
cp -n docs/examples/hotkeys.conf "$config_dir/hotkeys.conf"
```

Check the bindings and shell syntax, then start the listener from your desktop session. If the listener needs Accessibility or Input Monitoring access, it asks macOS to prompt for it. Run the listener again after granting access.

```sh
winch-hotkey -check
winch-hotkey
```

Use `-config PATH` to select a file explicitly and `-help` for usage. Stop the foreground listener with Control–C, and restart it after editing the config.

- Write a binding as `modifier + modifier - key : command` or `key : command` for a key without modifiers. Use `cmd`, `alt`, `ctrl`, or `shift`. Standard key names include letters, digits, arrows, function keys, `tab`, `space`, and `return`. Letters and digits use physical ANSI key positions. You can also use hexadecimal keycodes such as `0x30` for Tab.
- Each fresh matched press is consumed and starts one command, including when you tap Tab repeatedly with Option held. Holding a key does not repeat the command. Config errors include the file and line number.
- Commands run asynchronously with `/bin/sh -c`, inherit the listener's environment and working directory, and get empty stdin. Keep `winch` and `winch-switch` on the listener's `PATH` or use absolute executable paths.

## Start at login with launchd

From your logged-in macOS desktop, run the following command after creating your hotkey config.

```sh
make install-agent
```

This installs the binaries and loads a per-user LaunchAgent that starts `winch-hotkey` at login. The installer uses the [example plist](examples/io.github.cubicalmarks.winch-hotkey.plist) to set the executable, `PATH`, and XDG paths. It writes errors to `$XDG_STATE_HOME/winch/hotkey.log` (default `~/.local/state/winch/hotkey.log`). Use `PREFIX=/path/to/prefix` for a custom binary location. The installer checks the config with the agent’s arguments and XDG settings before loading it. Rerunning the target preserves the existing plist and reloads the agent after validation. [Apple's LaunchAgent guide](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/CreatingLaunchdJobs.html)

If the listener exits, check `StandardErrorPath` for the reason. After granting permissions, restart the loaded agent.

```sh
launchctl kickstart -k "gui/$(id -u)/io.github.cubicalmarks.winch-hotkey"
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

## skhd compatibility

`winch-hotkey` draws on skhd’s simple format for binding keys to shell commands. The config format is skhd-compatible for ordinary chord-to-command bindings. If you already have an skhd config, validate it before copying its bindings. [skhd](https://github.com/asmvik/skhd#readme)

```sh
winch-hotkey -config "${XDG_CONFIG_HOME:-$HOME/.config}/skhd/skhdrc" -check
```

Convert modes, per-app bindings, and directives to plain bindings before migrating.

Winch also works with skhd or any hotkey runner that launches shell commands. These example skhd bindings call the Winch executable directly.

```text
shift + cmd - left    : ~/.local/bin/winch focus left
shift + cmd - right   : ~/.local/bin/winch focus right
shift + cmd - up      : ~/.local/bin/winch focus up
shift + cmd - down    : ~/.local/bin/winch focus down

ctrl + alt - left     : ~/.local/bin/winch snap left -cycle -gap 8
ctrl + alt - space    : ~/.local/bin/winch snap center -cycle -gap 8
ctrl + alt - right    : ~/.local/bin/winch snap right -cycle -gap 8
ctrl + alt - return   : ~/.local/bin/winch snap fill
ctrl + alt - backspace : ~/.local/bin/winch undo
```

Press a left, center, or right snap shortcut again to cycle widths. If skhd has not picked up your changes, run `skhd --reload`.
