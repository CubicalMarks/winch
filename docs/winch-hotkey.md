# winch-hotkey

`winch-hotkey` is a macOS global shortcut listener. Each binding runs a shell command, so you can use it to start apps, run scripts, or call [Winch’s window commands](../README.md#use). The [Winch installer](../README.md#install) includes it.

## Configuration

The installer offers the [default shortcuts](examples/hotkeys.conf) and keeps existing configurations. Starting the listener now and at login is a separate choice.

| Shortcut | Action |
| --- | --- |
| Command–Tab | Switch windows across Spaces, replacing the macOS app switcher |
| Shift–Command–Tab | Cycle backwards across Spaces |
| Option–Tab | Switch windows on active Spaces |
| Shift–Option–Tab | Cycle backwards on active Spaces |
| Control–Command–Arrows | Focus in the chosen direction |
| Control–Command–Return | Focus the previous window across Spaces, skipping minimized windows and hidden apps. Press again to switch back. |
| Control–Option–Arrows | Move by 64 points |
| Fn–Control–Arrows | Move the right or bottom edge by 56 points to resize |
| Control–Option–1 / 2 / 3 | Snap left, center or right. Opposite sides share the split. Repeat to cycle widths |
| Control–Option–C | Center without resizing |
| Control–Option–Return | Fill the display |
| Control–Option–Backspace | Undo the last window change |
| Control–Option–Z | Toggle Zen. Press again to restore the other windows |

While the switcher is open, keep holding Command or Option. Press **M** to minimize or restore the selected window, **H** to hide or unhide its app, **W** to close the window or **Q** to quit the app. Press **S** to search by app, title or alias. Press **A** to edit the selected window’s aliases, then release the modifier. Return saves and Escape cancels the entry. Both return to the picker. To edit another window, select it and press **Command–A** or **Option–A** with the original modifier. These keys work inside the switcher without extra bindings.

To edit aliases directly on the focused window, add a shortcut such as `ctrl + cmd - a : winch alias -prompt`.

The Shift bindings use `winch-switch -reverse`. If your existing config binds Shift–Command–Tab to `winch focus last`, move that command to Control–Command–Return or another shortcut before using the new binding.

The starter shortcuts use `-smooth` for snapping, centering, filling the display and undo. Arrow keys move and resize windows immediately. Remove `-smooth` from any binding to make it instant.

**Fn–Control–Arrows override [macOS window tiling](https://support.apple.com/guide/mac-help/mchl9674d0b0/mac).** To keep native tiling, or if your keyboard handles Fn internally, replace `fn` with `shift` in the four resize bindings. If you use Control–Option for VoiceOver, remap those shortcuts before starting the listener.

Create `$XDG_CONFIG_HOME/winch/hotkeys.conf`, using `~/.config/winch/hotkeys.conf` when `XDG_CONFIG_HOME` is unset or empty. The listener uses the first readable file, starting with the user config and then searching `XDG_CONFIG_DIRS` in order. The system default is `/etc/xdg`. Relative XDG paths are ignored. [XDG Base Directory Specification](https://specifications.freedesktop.org/basedir/latest/)

For manual setup, download the [default config](examples/hotkeys.conf) to `~/Downloads`, then copy it into your user config directory and edit the bindings to suit your keyboard. The copy command preserves an existing file.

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

- Write a binding as `modifier + modifier - key : command` or `key : command` for a key without modifiers. Use `cmd`, `alt`, `ctrl`, `shift`, or `fn`. Fn requires a keyboard that reports Fn presses to macOS. Standard key names include letters, digits, arrows, function keys, `tab`, `space`, and `return`. Letters and digits use physical ANSI key positions. You can also use hexadecimal keycodes such as `0x30` for Tab.
- Each matched press starts a command. Holding the shortcut repeats it at the macOS key-repeat rate. Config errors include the file and line number.
- Commands run asynchronously with `/bin/sh -c`, inherit the listener's environment and working directory, and get empty stdin. Keep `winch` and `winch-switch` on the listener's `PATH` or use absolute executable paths.

## Edit shortcuts

Choose **Edit shortcuts** in Winch.app or run `winch-hotkey -edit`. Opening the same config again brings its window forward and keeps unsaved edits. You can open different configs in separate windows. Click a row to edit it, use its switch to enable or disable it, or hover over it to reveal the duplicate and remove buttons. If two commands share a shortcut, enabling one offers to disable the other. Disabling a binding comments it out with `#`. Comments, blank lines and untouched bindings keep their formatting.

Use **↑** and **↓** to select a shortcut, **Return** to edit it, and **Space** to enable or disable it. Press **⌘N** to add a shortcut, **⌘D** to duplicate the selected shortcut, or **⌘⌫** to remove it. Changes stay in the editor until you save. Press **⌘F** to search. From the search field, press **↓** to select the first result or **Return** to edit it.

Adding or duplicating a shortcut starts recording automatically. To change an existing shortcut, click its keycaps in the editor. The keycaps light up as you type. Release the key to accept it. Escape, clicking elsewhere or switching away cancels recording and keeps the previous binding. Recording requires Accessibility access. To enter a binding without recording, copy text such as `ctrl + alt - 1`, then right-click the keycaps and choose **Paste Shortcut**.

Choose an action and adjust its options while watching the generated command. Select **Shell command** to edit the command directly. Commands the controls cannot reproduce exactly open as shell commands.

Use **Tools → Key Inspector** to try a key combination without assigning it.

**Save** (⌘S) checks for duplicate shortcuts and shell syntax errors, requires at least one enabled shortcut and checks for external edits before replacing the file. **Save & Reload** (⇧⌘S) also restarts the registered login listener when it uses this executable and file. Restart a foreground listener manually.

Press **E** in `winch-manage` or run `winch-hotkey -edit-cli` to open the config in `$EDITOR`. If it’s unset or blank, Winch tries `$VISUAL`, then `vi`. After saving, choose **Reload shortcuts** or run `winch-hotkey -reload` to check the file and restart a registered listener.

Both editors use the login agent’s file when installed, otherwise the shell’s XDG search path. To work on another file, supply its path explicitly.

```sh
winch-hotkey -edit -config ./hotkeys.conf
winch-hotkey -edit-cli -config ./hotkeys.conf
```

## Identify a shortcut

- `winch-hotkey -watch` opens the key inspector. Hold modifiers to see them light up, then press a key. The full shortcut stays visible after release. Click the copy button to copy the binding. A checkmark confirms the copy. Clicking away pauses inspection.

  ![Key inspector showing Shift–Command–Tab as 0x30 and shift + cmd - tab.](../website/key-inspector.png)

- `winch-hotkey -watch-cli` stays in the foreground terminal. Run it directly in a focused local terminal with Accessibility access. A click ends the test. If you switch windows, the next key passes through and ends the test.

Both modes require Accessibility access and intercept shortcuts while focused. They print the physical key code and binding to standard output, separated by a tab. Copy the second column into your config and add a command.

```text
0x30	tab
0x0A	cmd - 0x0A
```

Press Escape to finish. Control–C also exits in terminal mode. Watch mode ignores repeats and runs no commands. Some system shortcuts may be reserved by macOS.

## Start at login with launchd

If you opted into login startup during installation, skip the manual setup below. The installer checks your bindings before loading the agent. Grant the listener its own permissions if prompted. Setup checks automatically for about a minute. Press Return to finish early without stopping the listener. If shortcuts already work, you can ignore an unconfirmed status. Open Winch.app again to manage startup or reload shortcuts. The login agent is associated with Winch.app and searches its bundled tools first, even if you skipped command links.

The LaunchAgent uses the `Interactive` process type for keyboard handling. It starts at login. With `KeepAlive` enabled, launchd restarts the listener after any exit, including `pkill`, and throttles rapid launches to one every 10 seconds. To stop it, use **Manage startup** in Winch.app or unload the job with `launchctl bootout`. Setup preserves existing plists. To adopt these settings on an older installation, remove and re-enable the agent in **Manage startup** after updating Winch. Back up any custom plist first.

If the agent starts with missing, empty or invalid bindings, it waits for a corrected file. It checks once a second and retries validation when the file or its contents change. If the shell validator fails to start or is interrupted by a signal, the agent logs the failure once and retries every 10 seconds, even without edits. If access is missing or revoked, it waits for Accessibility or Input Monitoring and reads the latest config when access returns. Setup can close while the listener waits. An active listener keeps its current bindings until you reload or restart it.

After checking your bindings, download the [example plist](examples/io.github.cubicalmarks.winch-hotkey.plist). Replace every `/Users/yourname` with your home directory and save the file as `~/Library/LaunchAgents/io.github.cubicalmarks.winch-hotkey.plist`. For a bundled install, set the first `ProgramArguments` entry to the full path to `Winch.app/Contents/MacOS/winch-hotkey` in your installation, prepend that executable’s directory to the agent’s `PATH` and add the string `io.github.cubicalmarks.winch-hotkey` under `AssociatedBundleIdentifiers`. If you use a custom config directory, add `XDG_CONFIG_HOME` to the plist’s `EnvironmentVariables`.

Stop any foreground listener with Control–C, then load the agent from your logged-in desktop.

```sh
mkdir -p "$HOME/.local/state/winch"
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/io.github.cubicalmarks.winch-hotkey.plist"
```

Use `winch-hotkey -config-path` to find the shortcut file even when it needs repair. Without a login agent, this uses your shell’s XDG settings. Use `winch-hotkey -check-agent PLIST` to check the target executable, arguments and bindings before registering a plist.

Run `winch-hotkey -status` to check the login listener. It prints `unloaded` when the job is unregistered, `stopped` when it has no process, `starting` while waiting for confirmation, `waiting-validator` while retrying the shell check, `waiting-config` or `waiting-permission` while the listener needs your attention, and `active` when shortcuts are ready.

The installer restarts a registered agent on updates. After editing an active listener’s bindings, use the same restart command. It checks the config specified by the agent before requesting a restart. Invalid bindings leave the running listener in place.

```sh
winch-hotkey -reload
```

Check `~/.local/state/winch/hotkey.log` for configuration errors or missing permissions. The login agent checks the log at startup and once an hour. If the file exceeds 128 KiB, Winch clears it and continues logging to the same file.

To unload the agent, run `launchctl bootout "gui/$(id -u)/io.github.cubicalmarks.winch-hotkey"`. After editing the plist, unload it and run the bootstrap command again.

## skhd compatibility

`winch-hotkey` draws on skhd’s simple format for binding keys to shell commands. The config format is skhd-compatible for ordinary chord-to-command bindings. If you already have an skhd config, validate it before copying its bindings. [skhd](https://github.com/asmvik/skhd#readme)

```sh
winch-hotkey -config "${XDG_CONFIG_HOME:-$HOME/.config}/skhd/skhdrc" -check
```

Convert modes, per-app bindings, and directives to plain bindings before migrating.

Winch also works with skhd or any hotkey runner that launches shell commands. These example skhd bindings call the Winch executable directly.

```text
ctrl + cmd - left    : ~/.local/bin/winch focus left
ctrl + cmd - right   : ~/.local/bin/winch focus right
ctrl + cmd - up      : ~/.local/bin/winch focus up
ctrl + cmd - down    : ~/.local/bin/winch focus down
ctrl + cmd - return  : ~/.local/bin/winch focus last

ctrl + alt - 1        : ~/.local/bin/winch snap left -smart -cycle -gap 8
ctrl + alt - 2        : ~/.local/bin/winch snap center -cycle -gap 8
ctrl + alt - 3        : ~/.local/bin/winch snap right -smart -cycle -gap 8
ctrl + alt - return   : ~/.local/bin/winch snap fill
ctrl + alt - backspace : ~/.local/bin/winch undo
```

Press a snap shortcut again to cycle widths. For example, snap one window to the left two thirds, then snap another to the right. With `-smart`, it takes the remaining third. If skhd has not picked up your changes, run `skhd --reload`.
