# winch-hotkey

The [Winch installer](../README.md#install) includes `winch-hotkey`, a global macOS shortcut listener. Each shortcut runs a shell command to launch an app, run a script or call [Winch’s window commands](../README.md#use).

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

In the switcher, hold Command or Option. **M** minimizes or restores the selected window, **H** hides or shows its app, **W** closes the window and **Q** quits the app. No extra bindings are needed.

Press **S** to search by app, title or alias, or **A** to edit aliases. Release the modifier before typing. In the alias editor, Return saves and Escape cancels. Both return to the picker. To edit another window, select it and press **Command–A** or **Option–A** with the original modifier.

To edit aliases directly on the focused window, add a shortcut such as `ctrl + cmd - a : winch alias -prompt`.

Shift bindings use `winch-switch -reverse`. If Shift–Command–Tab already runs `winch focus last`, move it to Control–Command–Return or another shortcut first.

Starter bindings use `-smooth` for snapping, centering, filling the display and undo. Remove it for instant changes. Arrow keys already move and resize instantly.

**Fn–Control–Arrows override [macOS window tiling](https://support.apple.com/guide/mac-help/mchl9674d0b0/mac).** To keep native tiling, or if your keyboard handles Fn internally, replace `fn` with `shift` in the four resize bindings. If you use Control–Option for VoiceOver, remap those shortcuts before starting the listener.

Create `$XDG_CONFIG_HOME/winch/hotkeys.conf` or, if `XDG_CONFIG_HOME` is empty or unset, `~/.config/winch/hotkeys.conf`. The first readable file wins. Winch checks the user config first, then `XDG_CONFIG_DIRS` in order (default `/etc/xdg`). It ignores relative XDG paths. [XDG Base Directory Specification](https://specifications.freedesktop.org/basedir/latest/)

For manual setup, download the [default config](examples/hotkeys.conf) to `~/Downloads`, copy it as shown and customize the bindings. The copy preserves existing files.

```sh
config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/winch"
mkdir -p "$config_dir"
cp -n "$HOME/Downloads/hotkeys.conf" "$config_dir/hotkeys.conf"
```

Check bindings and shell syntax, then start the listener from your desktop session. Allow [window control](../README.md#window-control) and, if requested, Input Monitoring. Then start the listener again.

```sh
winch-hotkey -check
winch-hotkey
```

Use `-config PATH` to select a file explicitly and `-help` for usage. Stop the foreground listener with Control–C, and restart it after editing the config.

- Use `modifier + modifier - key : command` or `key : command`. Modifiers are `cmd`, `alt`, `ctrl`, `shift` and `fn`. Your keyboard must report Fn to macOS for `fn` to work. Keys include letters and digits (physical ANSI positions), arrows, function keys, `tab`, `space` and `return`. Hexadecimal keycodes also work, such as `0x30` for Tab.
- Each matched press starts a command. Holding the shortcut repeats it at the macOS key-repeat rate. Config errors include the file and line number.
- Commands run asynchronously with `/bin/sh -c`, inherit the listener's environment and working directory, and get empty stdin. Keep `winch` and `winch-switch` on the listener's `PATH` or use absolute executable paths.

## Edit shortcuts

Choose **Edit shortcuts** in Winch.app or run `winch-hotkey -edit`. Each config opens in its own window. Reopening a config brings its window forward with unsaved edits intact.

Click a row to select it or double-click to edit. Use the switch to enable or disable a shortcut, or hover to duplicate or remove it. Enabling a conflicting shortcut offers to disable the other binding. Disabling adds `#`. Comments, blank lines and untouched bindings keep their formatting.

Select with **↑** and **↓**, edit with **Return** and toggle with **Space**. Use **⌘N** to add, **⌘D** to duplicate and **⌘⌫** to remove. Edits stay in the editor until you save. Press **⌘F** to search, then **↓** to select the first result or **Return** to edit it.

New and duplicated shortcuts start recording automatically. Click an existing shortcut’s keycaps to record again. Keys light up as you press them. Release to accept. Escape, clicking elsewhere or switching away keeps the old binding. Recording requires Accessibility. To skip recording, copy a binding like `ctrl + alt - 1`, right-click the keycaps and choose **Paste Shortcut**.

Adjust an action’s options to see the generated command. Choose **Shell command** to edit it directly. Commands the controls can’t reproduce exactly open in this mode.

- **Swap** exchanges the focused window with the one in the chosen direction. **Last** uses the most recently focused other window still on screen. Enable **Smooth animation** to animate the swap.
- **Edit aliases** opens the alias editor for the focused window (`winch alias -prompt`).
- **Focus alias** takes a case-sensitive name such as `editor` (`winch focus -alias editor`). You can save the shortcut before assigning the alias. The shortcut persists across logins, but you need to assign the name again each session.

Use **Tools → Key Inspector** to try a key combination without assigning it.

**Save** (⌘S) requires an enabled shortcut and checks for duplicates, shell syntax errors and external edits before replacing the file. **Save & Reload** (⇧⌘S) also reloads bindings in the login listener using this executable and config. The editor shows **Shortcuts reloaded** once the listener applies the bindings. **Reload unconfirmed** means no reply arrived within five seconds. Restart foreground listeners manually.

Choose **2** in `winch-manage` or run `winch-hotkey -edit-cli` to open the config in `$EDITOR`. If it’s unset or blank, Winch tries `$VISUAL`, then `vi`. After saving, choose **Reload shortcuts** or run `winch-hotkey -reload` to check and apply the file.

Both editors use the installed login agent’s file or fall back to the shell’s XDG search path. To override it, specify a path.

```sh
winch-hotkey -edit -config ./hotkeys.conf
winch-hotkey -edit-cli -config ./hotkeys.conf
```

## Identify a shortcut

- `winch-hotkey -watch` opens the key inspector. Hold modifiers to see them light up, then press a key. The shortcut stays visible after release. Click the copy button for the binding. A checkmark confirms it. Clicking away pauses inspection.

  ![Key inspector showing Shift–Command–Tab as 0x30 and shift + cmd - tab.](../website/key-inspector.png)

- Run `winch-hotkey -watch-cli` directly in a focused local terminal. A click ends the test. After a window switch, the next key passes through and ends the test.

Both modes require Accessibility and intercept shortcuts while focused. They print the physical key code and binding to stdout, separated by a tab. Copy the second column into your config and add a command.

```text
0x30	tab
0x0A	cmd - 0x0A
```

Press Escape to finish. Control–C also exits in terminal mode. Watch mode ignores repeats and runs no commands. Some system shortcuts may be reserved by macOS.

## Menu bar

Starting shortcuts during first-time interactive setup shows the Winch hook in the menu bar. Upgrades and repeat setup preserve your preference. Choose **4** in Winch.app or `winch-manage` to show or hide it.

```sh
winch-hotkey -menu show
winch-hotkey -menu hide
winch-hotkey -menu       # prints show or hide
```

The setting takes effect immediately if the listener is running, or at its next start. Winch saves `menubar = true` or `menubar = false` in the agent’s `$XDG_CONFIG_HOME/winch/winch.conf` (default `~/.config/winch/winch.conf`). If you edit it by hand, run `winch-hotkey -reload`.

- **Pause Shortcuts** lets keys pass through to other apps. Choose **Resume Shortcuts** to listen again. A dimmed hook means shortcuts are paused or unavailable.
- **Hide Menu Bar Icon** leaves shortcuts active, resuming them if paused.
- **Quit Winch** stops the listener until next login. To start sooner, open **Manage startup** in Winch.app. Standalone commands still work.

You can also run `winch-hotkey -pause` and `winch-hotkey -resume` without the icon. Pausing clears held shortcuts and leaves running commands alone. A restart resumes shortcuts.

Click the Winch version at the top of the hook menu or choose **About Winch** in the shortcut editor’s app menu. The window shows the installed version and links to the website, documentation and GitHub.

With Winch.app, choose **Check for Updates…** in the hook menu or the About window to check for a release. The same window shows the result, release notes and an option to install a newer version. Opening About alone never checks for updates. **Manage Winch** opens Terminal and uses the same installer.

The hook shows an arrow during reload, then a checkmark or warning.

## Focus tracking

Starting shortcuts during first-time setup enables **Track Window Focus** unless you already have a `winch.conf`. Upgrades and repeat setup preserve your settings.

Tracking includes mouse clicks and macOS app switches in the history used by `winch focus last`, `winch swap last` and the switcher. Toggle it in the hook menu or from Terminal.

```sh
winch-hotkey -track-focus on
winch-hotkey -track-focus off
winch-hotkey -track-focus       # prints on or off
```

The login listener applies changes immediately, even when the hook is hidden. If you edit `track_focus` in `winch.conf` by hand, set it to `true` or `false` and run `winch-hotkey -reload`.

If you started `winch-hotkey` in the foreground, restart it after changing this setting, including with `-track-focus`.

Pausing shortcuts leaves tracking active. Winch listens for Accessibility notifications from the active app. Apps that omit them may miss a switch.

## Start at login with launchd

If you enabled startup during installation, skip manual setup. The installer checks bindings before loading the agent. If Winch needs access, setup opens System Settings. After granting access, press **Return** in Terminal to restart the listener and check its status. If access is still missing, press **Return** to retry or enter **n** to finish. You can retry later under **Check permissions** in Winch.app. The agent is associated with Winch.app and searches its bundled tools first, even without command links.

The LaunchAgent starts at login with the `Interactive` process type for keyboard handling. With `KeepAlive`, launchd restarts it after any exit, including `pkill`, at most once every 10 seconds. Stop it with **Manage startup** in Winch.app or `launchctl bootout`. Setup preserves existing plists. The menu and live reload require the agent’s `WINCH_READY_FILE` setting. To adopt these settings after updating an older installation, back up any custom plist, then remove and re-enable the agent in **Manage startup**.

If bindings are missing, empty or invalid at startup, the agent checks once a second and retries validation when the file or contents change. If the shell validator can’t start or a signal interrupts it, the agent logs once and retries every 10 seconds even without edits. For missing or revoked Accessibility or Input Monitoring access, it waits and reads the latest config when access returns. You can close setup while it waits. Active listeners keep their bindings until reload or restart.

After checking your bindings, download the [example plist](examples/io.github.cubicalmarks.winch-hotkey.plist). Replace every `/Users/yourname` with your home directory and save the file as `~/Library/LaunchAgents/io.github.cubicalmarks.winch-hotkey.plist`. For a bundled install, set the first `ProgramArguments` entry to the full path to `Winch.app/Contents/MacOS/winch-hotkey` in your installation, prepend that executable’s directory to the agent’s `PATH` and add the string `io.github.cubicalmarks.winch-hotkey` under `AssociatedBundleIdentifiers`. If you use a custom config directory, add `XDG_CONFIG_HOME` to the plist’s `EnvironmentVariables`.

Stop any foreground listener with Control–C, then load the agent from your logged-in desktop.

```sh
mkdir -p "$HOME/.local/state/winch"
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/io.github.cubicalmarks.winch-hotkey.plist"
```

`winch-hotkey -config-path` locates even a broken config, using the shell’s XDG settings if no login agent exists. Before registration, `winch-hotkey -check-agent PLIST` checks the executable, arguments and bindings.

Run `winch-hotkey -status` to check the login listener. It prints `unloaded` when the job is unregistered, `stopped` when it has no process, `starting` while waiting for confirmation, `waiting-validator` while retrying the shell check, `waiting-config` or `waiting-permission` while the listener needs your attention, `paused` when suspended, and `active` when shortcuts are ready.

Both `winch-manage` and `winch-hotkey -reload` wait up to five seconds for confirmation. The command exits nonzero on failure or timeout. The running listener keeps its pause state and retains the old bindings if validation fails. Updates use a full restart (`winch-hotkey -restart`) to load the new executable. Older listeners without live reload support report a restart request instead.

```sh
winch-hotkey -reload
```

Check `~/.local/state/winch/hotkey.log` for config or permission errors. At startup and hourly, the login agent clears the file if it exceeds 128 KiB and continues logging there.

To unload the agent, run `launchctl bootout "gui/$(id -u)/io.github.cubicalmarks.winch-hotkey"`. After editing the plist, unload it and run the bootstrap command again.

## skhd compatibility

`winch-hotkey` uses [skhd](https://github.com/asmvik/skhd#readme) syntax for ordinary key combinations bound to shell commands. Validate your skhd config before copying bindings.

```sh
winch-hotkey -check "${XDG_CONFIG_HOME:-$HOME/.config}/skhd/skhdrc"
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

Repeat a snap shortcut to cycle widths. Snap one window left at two thirds, then another right with `-smart` to fill the remaining third. If skhd misses your changes, run `skhd --reload`.
