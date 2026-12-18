# winch-hotkey

`winch-hotkey` is a macOS global shortcut listener. Each binding runs a shell command, so you can use it to start apps, run scripts, or call [Winch’s window commands](../README.md#use). The [Winch installer](../README.md#install) includes it.

## Configuration

Create `$XDG_CONFIG_HOME/winch/hotkeys.conf`, using `~/.config/winch/hotkeys.conf` when `XDG_CONFIG_HOME` is unset or empty. The listener uses the first readable file, starting with the user config and then searching `XDG_CONFIG_DIRS` in order. The system default is `/etc/xdg`. Relative XDG paths are ignored. [XDG Base Directory Specification](https://specifications.freedesktop.org/basedir/latest/)

The [example config](examples/hotkeys.conf) groups arrow shortcuts by modifier pair. Shift–Command focuses windows, Shift–Option moves them, Shift–Control resizes them, and Control–Option snaps them. It replaces the macOS Command–Tab app switcher with window switching across Spaces and includes an optional Option–Tab binding for active Spaces, plus Zen and app shortcuts. Download it to `~/Downloads`, then copy it into your user config directory and edit the bindings to suit your keyboard.

```sh
config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/winch"
mkdir -p "$config_dir"
cp -n "$HOME/Downloads/hotkeys.conf" "$config_dir/hotkeys.conf"
```

Check the bindings and shell syntax, then start the listener from your desktop session. If the listener needs Accessibility or Input Monitoring access, it asks macOS to prompt for it. Run the listener again after granting access.

```sh
winch-hotkey -check
winch-hotkey
```

Use `-config PATH` to select a file explicitly and `-help` for usage. Stop the foreground listener with Control–C, and restart it after editing the config.

- Write a binding as `modifier + modifier - key : command` or `key : command` for a key without modifiers. Use `cmd`, `alt`, `ctrl`, or `shift`. Standard key names include letters, digits, arrows, function keys, `tab`, `space`, and `return`. Letters and digits use physical ANSI key positions. You can also use hexadecimal keycodes such as `0x30` for Tab.
- Each matched press starts a command. Holding the shortcut repeats it at the macOS key-repeat rate. Config errors include the file and line number.
- Commands run asynchronously with `/bin/sh -c`, inherit the listener's environment and working directory, and get empty stdin. Keep `winch` and `winch-switch` on the listener's `PATH` or use absolute executable paths.

## Start at login with launchd

After checking your bindings, download the [example plist](examples/io.github.cubicalmarks.winch-hotkey.plist). Replace every `/Users/yourname` with your home directory and save the file as `~/Library/LaunchAgents/io.github.cubicalmarks.winch-hotkey.plist`. If you use a custom config directory, add `XDG_CONFIG_HOME` to the plist’s `EnvironmentVariables`.

Stop any foreground listener with Control–C, then load the agent from your logged-in desktop.

```sh
mkdir -p "$HOME/.local/state/winch"
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/io.github.cubicalmarks.winch-hotkey.plist"
```

After updating Winch, changing bindings or granting permissions, restart the listener.

```sh
launchctl kickstart -k "gui/$(id -u)/io.github.cubicalmarks.winch-hotkey"
```

Check `~/.local/state/winch/hotkey.log` if the listener exits. To unload the agent, run `launchctl bootout "gui/$(id -u)/io.github.cubicalmarks.winch-hotkey"`. After editing the plist, unload it and run the bootstrap command again.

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
