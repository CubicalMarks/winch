# winch-hotkey

The [Winch installer](../README.md#install) includes `winch-hotkey`. Bind global shortcuts to shell commands, scripts, apps or [Winch’s window commands](../README.md#use).

## Configuration

Setup offers [default shortcuts](examples/hotkeys.conf), preserves existing configs and asks separately about starting now and at login.

| Shortcut | Action |
| --- | --- |
| Command–Tab | Switch windows across Spaces, replacing the macOS app switcher |
| Shift–Command–Tab | Cycle backwards across Spaces |
| Option–Tab | Switch windows on active Spaces |
| Shift–Option–Tab | Cycle backwards on active Spaces |
| Control–Command–Arrows | Focus in the chosen direction |
| Control–Command–Return | Focus the previous window across Spaces, skipping minimized windows and hidden apps. Press again to switch back. |
| Control–Option–Command–Arrows | Move by 64 points |
| Control–Option–Command–Return | Center the window under the pointer |
| Fn–Control–Arrows | Move the right or bottom edge by 56 points to resize |
| Control–Option–Arrows | Snap in any direction. Opposite sides share the split. Repeat to cycle sizes. Up and down preserve width. |
| Control–Option–U / I / J / K | Snap to the top left, top right, bottom left or bottom right |
| Control–Option–F | Snap to a full-height center column. Repeat to cycle widths |
| Control–Option–C | Center without resizing |
| Control–Option–Return | Fill the display |
| Control–Option–Backspace | Undo the last window change |
| Control–Option–Z | Toggle Zen. Press again to restore the other windows |

**Optional desktops.** Uncomment the desktop bindings in the starter config and reload. Control–Comma and Control–Period switch to the previous and next desktops on the pointer’s display. Control–Return switches back. Add Option–Command to comma or period to move the focused window and follow it on its own display.

In the switcher, hold Command or Option. **M** minimizes or restores, **H** hides or shows the app, **W** closes the window and **Q** quits the app. No extra bindings needed.

Press **S** to search by app, title or alias, or **A** to edit aliases. Release the modifier before typing. In the alias editor, Return saves and Escape cancels. Both return to the picker. To edit another window, select it and press **A** with the original modifier.

For the focused window, bind `ctrl + cmd - a : winch alias -prompt`.

Shift bindings use `winch-switch -reverse`. If Shift–Command–Tab runs `winch focus last`, rebind it first, e.g. to Control–Command–Return.

Remove `-smooth` for instant snaps, centering, fill, summon and undo. Arrow keys already move and resize instantly.

**Fn–Control–Arrows override [macOS window tiling](https://support.apple.com/guide/mac-help/mchl9674d0b0/mac).** To keep tiling or accommodate keyboards that handle Fn internally, remap the four resize bindings. Remap Control–Option before starting if you use it for VoiceOver.

Winch checks `$XDG_CONFIG_HOME/winch/hotkeys.conf` (default `~/.config/winch/hotkeys.conf`), then `winch/hotkeys.conf` under each `XDG_CONFIG_DIRS` entry (default `/etc/xdg`). The first readable file wins. Relative XDG paths are ignored. [XDG Base Directory Specification](https://specifications.freedesktop.org/basedir/latest/)

For manual setup, download the [default config](examples/hotkeys.conf) to `~/Downloads`. Copy it without overwriting existing files, then edit your bindings.

```sh
config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/winch"
mkdir -p "$config_dir"
cp -n "$HOME/Downloads/hotkeys.conf" "$config_dir/hotkeys.conf"
```

From your desktop session, check bindings and shell syntax, then start the listener. Grant [window control](../README.md#window-control) and any requested Input Monitoring access, then restart.

```sh
winch-hotkey -check
winch-hotkey
```

Use `-config PATH` for a specific file or `-help` for usage. After edits, stop the foreground listener with Control–C and start it again.

- Write `modifier + modifier - key : command` or `key : command`. Use `cmd`, `alt`, `ctrl`, `shift` or `fn` (if macOS receives Fn). Keys include letters and digits by physical ANSI position, arrows, function keys, `tab`, `space`, `return` and hex codes like `0x30` for Tab.
- Each press runs a command. Holding repeats at the macOS rate. Errors identify the file and line.
- Commands run asynchronously via `/bin/sh -c` with the listener’s environment, working directory and empty stdin. Keep `winch` and `winch-switch` on its `PATH` or use absolute paths.

## Edit shortcuts

Choose **Edit shortcuts** in Winch.app or run `winch-hotkey -edit`. Each config has its own window. Reopening brings unsaved edits forward.

Click to select, double-click to edit, or hover to duplicate or remove. The switch toggles a binding. Enabling a conflict offers to disable the other shortcut. Disabling adds `#`. Comments, blank lines and untouched bindings retain their formatting.

Select with **↑/↓**, edit with **Return**, toggle with **Space**. **⌘N** adds, **⌘D** duplicates and **⌘⌫** removes. **⌘F** searches, then **↓** selects the first result or **Return** edits it. Changes stay local until saved.

New and duplicated shortcuts record automatically. Click keycaps to re-record (requires Accessibility). Keys light up as you press them. Release to accept. Escape, clicking elsewhere or switching away cancels. Alternatively, copy a binding like `ctrl + alt - 1`, right-click the keycaps and choose **Paste Shortcut**.

Changing options updates the generated command. **Shell command** lets you edit it directly and opens automatically for commands the controls can’t reproduce exactly.

- **Swap** exchanges windows in the chosen direction. **Last** uses the previous visible window. **Smooth animation** animates the swap.
- **Edit aliases** names the focused window (`winch alias -prompt`).
- Under **Focus → Last**, turn on **Visible desktops only** (`winch focus last -visible`) to switch between windows across displays without switching Spaces.
- **Focus alias** accepts a case-sensitive name like `editor` (`winch focus -alias editor`). Save the shortcut even before assigning the alias. Only the shortcut persists across logins.

Try combinations without assigning them in **Tools → Key Inspector**.

**Save** (⌘S) requires an enabled shortcut and checks for duplicates, shell syntax errors and external edits. **Save & Reload** (⇧⌘S) also updates the login listener using this executable and config. **Shortcuts reloaded** confirms success. **Reload unconfirmed** means no reply within five seconds. Restart foreground listeners manually.

Option **2** in `winch-manage` or `winch-hotkey -edit-cli` opens `$EDITOR`, falling back to `$VISUAL` then `vi` for blank or unset values. After saving, choose **Reload shortcuts** or run `winch-hotkey -reload` to validate and apply.

Both editors use the login agent’s file, falling back to the shell’s XDG search path. Override with `-config PATH`.

```sh
winch-hotkey -edit -config ./hotkeys.conf
winch-hotkey -edit-cli -config ./hotkeys.conf
```

## Identify a shortcut

- `winch-hotkey -watch` opens the key inspector. Modifiers light up and the shortcut stays visible after release. Click the copy button for the binding. A checkmark confirms it. Clicking away pauses inspection.

  ![Key inspector showing Shift–Command–Tab as 0x30 and shift + cmd - tab.](../website/key-inspector.png)

- Run `winch-hotkey -watch-cli` in a focused local terminal. Clicking ends the test. After switching windows, the next key passes through and ends it.

Both require Accessibility, intercept shortcuts while focused and print the physical key code and binding to stdout, separated by a tab. Copy column two into your config and add a command.

```text
0x30	tab
0x0A	cmd - 0x0A
```

Escape exits either mode. Control–C also exits terminal mode. Neither runs commands or repeats keys. macOS reserves some shortcuts.

## Menu bar

Starting shortcuts during first setup shows the hook unless `winch.conf` already exists. Upgrades and repeat setup preserve your preference. Option **4** in Winch.app or `winch-manage` toggles it.

<img src="../website/hook.png" width="188" alt="Winch menu bar hook with shortcut controls and Track Window Focus enabled.">

```sh
winch-hotkey -menu show
winch-hotkey -menu hide
winch-hotkey -menu       # prints show or hide
```

Changes apply immediately or when the listener starts. The agent stores `menubar = true` or `menubar = false` in `$XDG_CONFIG_HOME/winch/winch.conf` (default `~/.config/winch/winch.conf`). Run `winch-hotkey -reload` after manual edits.

- **Pause Shortcuts** passes keys to apps until you choose **Resume Shortcuts**, hide the hook or restart. A dimmed hook means paused or unavailable.
- **Hide Menu Bar Icon** keeps shortcuts active.
- **Quit Winch** stops shortcuts until next login. Restart sooner via **Manage startup** in Winch.app. Standalone commands still work.

`winch-hotkey -pause` and `-resume` work even without the icon. Pausing clears held shortcuts but leaves commands running.

Click the version in the hook menu or choose **About Winch** in the editor for version details and links to the website, docs and GitHub.

With Winch.app, **Check for Updates…** in either place shows release notes and available updates to install. Opening About alone never checks. **Manage Winch** uses the same installer in Terminal.

During reload, the hook shows an arrow, then a checkmark or warning.

## Focus tracking

First-time shortcut setup also enables **Track Window Focus** unless `winch.conf` exists. Upgrades and repeat setup preserve it.

Tracking adds clicks and macOS app switches to the history for `winch focus last`, `winch swap last` and the switcher. Toggle it from the hook or Terminal.

```sh
winch-hotkey -track-focus on
winch-hotkey -track-focus off
winch-hotkey -track-focus       # prints on or off
```

The login listener updates immediately, even with the hook hidden. After editing `track-focus` (`true` or `false`) in `winch.conf`, run `winch-hotkey -reload`.

Restart foreground listeners after any change, including `-track-focus`.

Tracking continues while paused. Winch may miss switches if the active app omits Accessibility notifications.

## Start at login with launchd

Enable shortcuts at login during setup or in **Manage startup** in Winch.app. Setup validates bindings and opens System Settings for missing permissions. Press **Return** in Terminal to restart and verify, or **n** to finish. Retry with **Return** or **Check permissions** later.

Reload shortcuts from `winch-manage` or Terminal.

```sh
winch-hotkey -reload
```

Live reload preserves pause state and keeps existing shortcuts if validation fails. Both wait up to five seconds for confirmation. The command exits nonzero on failure or timeout. Older listeners report a restart request instead. Updates use `winch-hotkey -restart` to load the new executable.

<details>
<summary>Listener status and troubleshooting</summary>
<div>

Run `winch-hotkey -status` to check the login listener.

- `active` means ready, `paused` means suspended and `starting` awaits confirmation.
- `unloaded` means unregistered and `stopped` means no process.
- `waiting-config` checks missing, empty or invalid configs every second and revalidates changes. `winch-hotkey -config-path` locates even broken configs, using shell XDG settings without an agent.
- `waiting-validator` logs once and retries every 10 seconds if the shell check can’t start or a signal interrupts it.
- `waiting-permission` waits for Accessibility or Input Monitoring, then reads the latest config. You can close setup meanwhile.

Active listeners keep bindings until reload or restart. Check `~/.local/state/winch/hotkey.log` for errors. At startup and hourly, Winch clears the log if it exceeds 128 KiB.

</div>
</details>

<details>
<summary>Startup behaviour and upgrades</summary>
<div>

Winch.app’s login agent uses `Interactive` for keyboard handling and searches its bundled tools first, even without links. `KeepAlive` restarts it after any exit (including `pkill`), at most once every 10 seconds. Stop it via **Manage startup** or `launchctl bootout`.

Setup preserves existing plists. The hook and live reload require `WINCH_READY_FILE`. To upgrade an older agent, back up custom plists, then remove and re-enable it in **Manage startup**.

</div>
</details>

<details>
<summary>Set up launchd manually</summary>
<div>

Check your bindings, download the [example plist](examples/io.github.cubicalmarks.winch-hotkey.plist) and replace every `/Users/yourname` with your home directory. Save as `~/Library/LaunchAgents/io.github.cubicalmarks.winch-hotkey.plist`.

- For Winch.app, set the first entry in `ProgramArguments` to the absolute path of `Winch.app/Contents/MacOS/winch-hotkey`. Prepend its directory to `PATH` and add `io.github.cubicalmarks.winch-hotkey` to `AssociatedBundleIdentifiers`.
- For a custom config directory, set `XDG_CONFIG_HOME` in `EnvironmentVariables`.

Validate the executable, arguments and bindings with `winch-hotkey -check-agent PLIST`. Stop foreground listeners with Control–C, then load the agent from your desktop session.

```sh
mkdir -p "$HOME/.local/state/winch"
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/io.github.cubicalmarks.winch-hotkey.plist"
```

Unload with `launchctl bootout "gui/$(id -u)/io.github.cubicalmarks.winch-hotkey"`. After plist edits, unload and bootstrap again.

</div>
</details>

## skhd compatibility

`winch-hotkey` supports ordinary [skhd](https://github.com/asmvik/skhd#readme) shell bindings. Validate your skhd config before copying them.

```sh
winch-hotkey -check "${XDG_CONFIG_HOME:-$HOME/.config}/skhd/skhdrc"
```

Convert modes, per-app bindings, and directives to plain bindings before migrating.

Any shortcut runner that launches shell commands can run Winch, including skhd.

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
