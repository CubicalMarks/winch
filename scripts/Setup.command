#!/bin/sh
set -eu
resources=$(dirname "$(realpath "$0")")
app=$(cd "$resources/../.." && pwd -P)
tools="$app/Contents/MacOS"
dest="${HOME:?}/.local/bin"
manager="$dest/winch-manage"
manual="$HOME/.local/share/man/man1/winch.1"
completion="$HOME/.local/share/zsh/site-functions/_winch"
label=io.github.cubicalmarks.winch-hotkey
agent="$HOME/Library/LaunchAgents/$label.plist"
service="gui/$(id -u)/$label"
state="$HOME/.local/state/winch"
mode=${1:-finder}
if [ "${0##*/}" = winch-manage ]; then
    mode=manage
    if [ "$#" -gt 0 ]; then
        case "$*" in
            -h|-help|--help)
                echo "Usage: winch-manage"
                echo "Open the interactive Winch.app menu in this terminal."
                exit 0 ;;
            *) echo "Usage: winch-manage" >&2; exit 1 ;;
        esac
    fi
fi
build=$(codesign -dv --verbose=4 "$app" 2>&1 | sed -n 's/^CDHash=//p')
record_setup() {
    mkdir -p "$state"
    printf '%s\n' "$build" > "$state/setup"
}
interactive=false
case "$mode" in
    --no-setup|update|development) ;;
    *)
        if [ -t 1 ] && ( : </dev/tty ) 2>/dev/null; then
            exec 3</dev/tty
            interactive=true
        fi ;;
esac

if [ "$mode" = manage ] && ! "$interactive"; then
    echo "Run winch-manage in an interactive terminal." >&2
    exit 1
fi

heading() {
    if "$interactive" && [ "${TERM:-}" != dumb ] && [ -z "${NO_COLOR:-}" ]; then
        printf '\n\033[1;36m%s\033[0m\n' "$1"
    else
        printf '\n%s\n' "$1"
    fi
}

finish() {
    divider='────────────────────────────────────────────────────────'
    printf '\n%s\n  %s' "$divider" "$1"
    if [ "$mode" = finder ] && [ "${first_setup:-false}" = false ]; then printf ' You can close this window.'; fi
    printf '\n%s\n' "$divider"
}

ask() {
    "$interactive" || return 1
    while :; do
        printf '%s %s ' "$1" "$2"
        IFS= read -r answer <&3 || { interactive=false; return 1; }
        case "$answer" in
            y|Y|yes|Yes|YES) return 0 ;;
            n|N|no|No|NO) return 1 ;;
            '') [ "$2" = '[Y/n]' ]; return ;;
            *) echo "Please enter y or n." ;;
        esac
    done
}

# Inspect common startup files without running user shell code.
profile_lines() {
    for file in "$profile" "$login_profile"; do
        if [ -f "$file" ]; then sed 's/#.*//' "$file"; fi
    done
}

can_append() {
    [ -n "$profile" ] && [ ! -L "$profile" ] && { [ ! -e "$profile" ] || [ -f "$profile" ]; }
}

configure_shell() {
    profile=''
    login_profile=''
    case "${SHELL:-}" in
        */zsh)
            profile="${ZDOTDIR:-$HOME}/.zshrc"
            login_profile="${ZDOTDIR:-$HOME}/.zprofile" ;;
        */bash)
            profile="$HOME/.bash_profile"
            for file in .bash_profile .bash_login .profile; do
                if [ -f "$HOME/$file" ]; then profile="$HOME/$file"; break; fi
            done ;;
    esac
    configure_path
    configure_completion
}

configure_path() {
    line='export PATH="$PATH:$HOME/.local/bin"'
    case ":${PATH}:" in *":$dest:"*) return ;; esac
    echo
    echo "Your shell needs ~/.local/bin on PATH to find Winch."
    if profile_lines | sed -nE 's/^[[:space:]]*(export[[:space:]]+)?(PATH|path)\+?=//p' |
        tr ':()[:space:]' '\n' | sed -E 's/"//g; s|/$||' |
        grep -Fxq -e "$dest" -e '~/.local/bin' -e '$HOME/.local/bin' -e '${HOME}/.local/bin'; then
        echo "Already configured. Open a new terminal to use winch."
        return
    fi
    if can_append && [ ! -e "$profile" ]; then
        echo "Winch can create $profile for you."
    fi
    if can_append && ask "Add ~/.local/bin to PATH in $profile?" '[y/N]'; then
        if printf '\n%s\n' "$line" >> "$profile"; then
            echo "Configured $profile. Open a new terminal to use winch."
            return
        fi
    fi
    echo "For zsh or bash, run this in the current terminal:"
    echo "  $line"
}

configure_completion() {
    case "${SHELL:-}" in */zsh) ;; *) return ;; esac
    points_to "$completion" "$resources/_winch" || return 0
    if profile_lines | grep -Eq '(\.local/share/zsh/site-functions|_winch[[:space:]]+winch)'; then
        return
    fi
    if ! can_append; then
        echo "For Winch completions, add this before compinit in $profile:"
        echo '  fpath+=("$HOME/.local/share/zsh/site-functions")'
        return
    fi
    ask "Enable Tab completion for Winch commands in $profile?" '[y/N]' || return 0
    if cat >> "$profile" <<'EOF'

# Winch completions
if [[ -r "$HOME/.local/share/zsh/site-functions/_winch" ]]; then
    fpath+=("$HOME/.local/share/zsh/site-functions")
    if (( $+functions[compdef] )); then
        autoload -Uz _winch && compdef -n _winch winch winch-hotkey winch-switch
    else
        autoload -Uz compinit && compinit
    fi
fi
EOF
    then
        echo "Open a new terminal and try typing winch snap followed by a space and Tab."
    else
        echo "Could not configure completions in $profile." >&2
    fi
}

select_config() {
    config=$("$tools/winch-hotkey" -config-path)
}

products="winch winch-switch winch-hotkey"

points_to() {
    [ -L "$1" ] && [ "$(readlink "$1")" = "$2" ]
}

linked() {
    points_to "$dest/$1" "$tools/$1"
}

all_linked() {
    for product in $products; do linked "$product" || return 1; done
}

check_link() {
    points_to "$1" "$2" && return 0
    if [ -e "$1" ] || [ -L "$1" ]; then
        echo "Keeping $1. Resolve the name conflict and run setup again." >&2
        return 1
    fi
    return 0
}

link_optional() {
    check_link "$1" "$2" || return 0
    [ -L "$1" ] && return 0
    if ! mkdir -p "${1%/*}" || ! ln -sh "$2" "$1"; then
        echo "Could not create link at $1." >&2
    fi
}

link_extras() {
    all_linked || return 0
    link_optional "$manager" "$resources/Setup.command"
    link_optional "$manual" "$resources/winch.1"
    link_optional "$completion" "$resources/_winch"
}

check_links() {
    for product in $products; do
        check_link "$dest/$product" "$tools/$product" || return 1
    done
    if [ "$mode" = development ]; then
        target_resources="${tools%/*}/Resources"
        check_link "$manager" "$target_resources/Setup.command" || return 1
        check_link "$manual" "$target_resources/winch.1" || return 1
        check_link "$completion" "$target_resources/_winch" || return 1
    fi
}

link_tools() {
    check_links || return 1
    mkdir -p "$dest" || return 1
    for product in $products; do
        linked "$product" && continue
        ln -sh "$tools/$product" "$dest/$product" || return 1
        echo "  ✓ Linked $product"
    done
}

loaded() { [ -f "$agent" ] && launchctl print "$service" >/dev/null 2>&1; }

start_listener() {
    /bin/sh "$resources/install-agent.sh" "$HOME/.local" "$app"
}

show_permission_help() {
    privacy=x-apple.systempreferences:com.apple.preference.security
    open "$privacy?Privacy_Accessibility" 2>/dev/null || open "$privacy?Privacy" 2>/dev/null || true
    echo "Waiting for shortcuts. Open System Settings → Privacy & Security"
    if "$uses_override"; then
        echo "→ $control_pane."
        echo
        echo "1. Click + and select Winch under Recently Requested."
        echo "   If missing, use Choose App… and select $app."
        echo "2. For control across all apps, select Override System Protections."
        echo "3. Review each item. If you agree, click OK for each one, then"
        echo "   Allow System & App Protection Override."
        echo
    else
        echo "→ $control_pane and enable Winch."
        echo "If Winch is missing, click + and select $app."
    fi
    echo "If window control is already enabled, check Privacy & Security"
    echo "→ Input Monitoring and allow Winch if requested."
}

wait_for_listener() {
    # Give launchd a moment to publish the new listener's status.
    remaining=${1:-3}
    while :; do
        status=$("$tools/winch-hotkey" -status) || status=unknown
        case "$status" in
            starting|stopped) ;;
            *) break ;;
        esac
        if [ "$remaining" -eq 0 ]; then break; fi
        sleep 1
        remaining=$((remaining - 1))
    done
}

check_listener() {
    started=false
    prompted=false
    while :; do
        wait_for_listener
        if [ "$status" = stopped ] && ! "$started"; then
            started=true
            launchctl kickstart "$service" || return 1
            continue
        fi
        if [ "$status" = paused ]; then echo "  • Keyboard shortcuts paused."; return 0; fi
        if [ "$status" = active ]; then
            echo "  ✓ Keyboard shortcuts active."
            if "$uses_override"; then
                echo "For a quieter menu bar, turn off Live Updates in the Winch indicator."
            fi
            if select_config && cmp -s "$config" "$resources/hotkeys.conf"; then echo "Try ⌘ Tab to switch windows."; fi
            return 0
        fi
        if [ "$status" = waiting-validator ]; then
            echo "Winch couldn’t run the shell validator. It will retry automatically."
            return 0
        fi
        if [ "$status" = waiting-config ]; then
            echo "Waiting for valid shortcuts. Save a corrected config to resume automatically."
            "$tools/winch-hotkey" -check-agent "$agent" || true
            return 0
        fi
        if [ "$status" != waiting-permission ]; then break; fi
        if "$prompted"; then
            ask "Winch still needs permission. Press Return to retry or n to finish." '[Y/n]' || break
        else
            prompted=true
            show_permission_help
            ask "After granting access, press Return to restart shortcuts or n to finish." '[Y/n]' || break
        fi
        if ! "$tools/winch-hotkey" -restart; then
            echo "Couldn’t restart shortcuts. Check the error above." >&2
            return 1
        fi
    done
    if [ "$status" = waiting-permission ]; then
        echo "Shortcuts are waiting for permission. Choose Check permissions in Winch.app to retry."
    else
        echo "Setup couldn’t confirm shortcut status. If shortcuts work, you’re all set."
        echo "Otherwise, grant access and open Winch.app to reload shortcuts."
    fi
    log=$(plutil -extract StandardErrorPath raw "$agent" 2>/dev/null || true)
    if [ -n "$log" ]; then echo "Listener log: $log"; fi
}

offer_shortcuts() {
    echo "  ⌘ Tab          Switch windows across Spaces (replaces the Mac app switcher)"
    echo "  ⇧ ⌘ Tab        Cycle backwards across Spaces"
    echo "  ⌥ Tab          Switch windows on active Spaces"
    echo "  ⇧ ⌥ Tab        Cycle backwards on active Spaces"
    echo "  ⌃ ⌘ arrows     Focus windows"
    echo "  ⌃ ⌘ Return     Focus the previous window across Spaces"
    echo "  ⌃ ⌥ ⌘ arrows   Move windows"
    echo "  ⌃ ⌥ ⌘ Return   Summon the window to the pointer"
    echo "  Fn ⌃ arrows    Resize windows (overrides macOS tiling)"
    echo "  ⌃ ⌥ arrows     Snap in any direction, repeat to cycle sizes"
    echo "  ⌃ ⌥ U/I/J/K    Snap to corners"
    echo "  ⌃ ⌥ F          Snap to a center column"
    echo "  ⌃ ⌥ C          Center without resizing"
    echo "  ⌃ ⌥ Return     Fill the display"
    echo "  ⌃ ⌥ ⌫          Undo"
    echo "  ⌃ ⌥ Z          Toggle Zen (press again to restore)"
    echo
    echo "If you use VoiceOver with Control–Option, edit these bindings before starting."
    ask "Create these shortcuts in $config?" '[Y/n]' || return 1
    mkdir -p "$(dirname "$config")" || return 1
    (set -C; cat "$resources/hotkeys.conf" > "$config") || return 1
    echo "  ✓ Created $config"
}

# Never create a starter file over a missing explicit -config target.
missing_shortcuts() {
    [ -f "$agent" ] && [ ! -e "$config" ] && [ ! -L "$config" ] || return 1
    ! plutil -extract ProgramArguments.1 raw "$agent" >/dev/null 2>&1
}

refresh_install() {
    if ! select_config; then
        if "$interactive"; then return 0; fi
        return 1
    fi
    restored=false
    if missing_shortcuts; then
        echo "Your shortcut file is missing at $config."
        if ! "$interactive"; then
            echo "Open Winch.app to restore the starter shortcuts."
            return 0
        fi
        heading "Keyboard shortcuts"
        offer_shortcuts || return 0
        restored=true
    elif [ "$mode" = finder ] && [ "$(cat "$state/setup")" = "$build" ]; then
        return 0
    fi
    if ! loaded || "$tools/winch-hotkey" -restart; then
        if [ -f "$state/setup" ]; then record_setup; fi
        if "$restored" && loaded; then check_listener || return 0; fi
    else
        echo "Couldn’t reload shortcuts. Check the error above, then edit and reload them in Winch.app." >&2
        if ! "$interactive"; then return 1; fi
    fi
}

configure_shortcuts() {
    heading "Keyboard shortcuts"
    select_config || return 1
    if [ -e "$config" ] || [ -L "$config" ]; then
        echo "Keeping your shortcuts at $config."
        [ -f "$config" ] || return 0
    elif [ -f "$agent" ] && ! missing_shortcuts; then
        echo "Restore your configured shortcut file at $config before starting." >&2
        return 1
    else
        offer_shortcuts || return 0
    fi
    echo
    echo "Winch listens for shortcuts, runs your commands locally and manages windows."
    if "$uses_override"; then
        echo "macOS lists everything this access allows, including control of other apps"
        echo "and access to private data. Review each item before deciding."
    fi
    echo "The switcher asks for Screen Recording for thumbnails on first use."
    if loaded; then
        "$tools/winch-hotkey" -restart || return 1
    elif ask "Start winch-hotkey now and at login?" '[Y/n]'; then
        first_listener=false
        if [ ! -e "$state/setup" ] && [ ! -e "$agent" ]; then first_listener=true; fi
        start_listener || return 1
        if "$first_listener"; then
            # A new agent inherits launchd's config home unless setup supplied one.
            case "${XDG_CONFIG_HOME:-}" in
                /*) directory=$XDG_CONFIG_HOME ;;
                *) directory=$(launchctl getenv XDG_CONFIG_HOME || true) ;;
            esac
            case "$directory" in /*) ;; *) directory="$HOME/.config" ;; esac
            preferences="$directory/winch/winch.conf"
            if [ ! -e "$preferences" ] && [ ! -L "$preferences" ]; then
                if "$tools/winch-hotkey" -menu show; then
                    echo "Click the Winch hook for shortcuts and updates. Choose Hide Menu Bar Icon to hide it."
                fi
                if "$tools/winch-hotkey" -track-focus on; then
                    echo "Focus history includes mouse clicks and app switches. Uncheck Track Window Focus to turn this off."
                fi
            fi
        fi
    else
        return 0
    fi
    check_listener
}

show_examples() {
    printf '\nTry a command, or close this window when you’re done.\n\n'
    printf '  %s snap left\n  %s undo\n  %s -help\n\n' "$1" "$1" "$1"
}

remove_agent() {
    if [ ! -e "$agent" ]; then return 0; fi
    if [ -L "$agent" ] || [ "$(plutil -extract Label raw "$agent")" != "$label" ] ||
        [ "$(plutil -extract Program raw "$agent" 2>/dev/null || plutil -extract ProgramArguments.0 raw "$agent")" != "$tools/winch-hotkey" ]; then
        echo "This copy of Winch doesn’t own $agent. Keeping it." >&2
        return 1
    fi
    if loaded; then launchctl bootout "$service"; fi
    unlink "$agent"
    echo "  ✓ Removed Winch login agent."
}

manage_startup() {
    if [ ! -f "$agent" ]; then
        configure_shortcuts || return 0
    elif loaded; then
        if ask "Stop shortcuts and remove the login agent?" '[y/N]'; then remove_agent; fi
    elif ask "Start the installed login agent now?" '[Y/n]'; then
        if start_listener; then check_listener || return 0; fi
    elif ask "Remove the unloaded login agent?" '[y/N]'; then
        remove_agent
    fi
}

uninstall() {
    ask "Remove the login agent and command links? Your config and shell profile will stay." '[y/N]' || return 0
    remove_agent
    for product in $products; do
        if linked "$product"; then
            unlink "$dest/$product"
            echo "  ✓ Removed $product link."
        fi
    done
    if points_to "$manager" "$resources/Setup.command"; then unlink "$manager"; fi
    if points_to "$manual" "$resources/winch.1"; then unlink "$manual"; fi
    if points_to "$completion" "$resources/_winch"; then unlink "$completion"; fi
    if [ -f "$state/setup" ]; then unlink "$state/setup"; fi
    echo "  ✓ Kept your config and shell profile."
    if open -R "$app" 2>/dev/null; then
        printf '\nMove the selected Winch.app to the Trash to finish.\n'
    else
        printf '\nMove %s to the Trash to finish.\n' "$app"
    fi
    finish "Winch cleanup complete."
    exit 0
}

manage() {
    while :; do
        echo
        status=$("$tools/winch-hotkey" -status) || status=unknown
        case "$status" in
            paused) echo "  • Keyboard shortcuts paused" ;;
            active) echo "  ✓ Keyboard shortcuts active" ;;
            waiting-config) echo "  • Waiting for a valid shortcut config" ;;
            waiting-validator) echo "  • Waiting for the shell validator" ;;
            waiting-permission) echo "  • Waiting for keyboard permissions" ;;
            *) echo "  • Keyboard shortcut status unconfirmed" ;;
        esac
        if all_linked; then echo "  ✓ Terminal commands linked"; fi
        if [ -f "$agent" ]; then
            if loaded; then echo "  ✓ Login agent loaded"; else echo "  • Login agent installed but unloaded"; fi
        fi
        if [ "$("$tools/winch-hotkey" -menu)" = show ]; then
            action=hide
            title=Hide
        else
            action=show
            title=Show
        fi
        printf '\n  1  Edit shortcuts\n  2  Edit shortcuts in text editor\n  3  Reload shortcuts\n'
        printf '\n  4  %s menu bar icon\n  5  Manage startup\n  6  Check permissions\n' "$title"
        printf '\n  7  Check for updates\n  8  Run setup again\n  9  Uninstall\n\n  Q  Quit\n\nChoose an option: '
        IFS= read -r choice <&3 || exit 0
        case "$choice" in
            1) select_config || continue
               if [ -f "$config" ]; then "$tools/winch-hotkey" -edit || continue; else configure_shortcuts || continue; fi ;;
            2) "$tools/winch-hotkey" -edit-cli <&3 || continue ;;
            3) "$tools/winch-hotkey" -reload || continue ;;
            4) "$tools/winch-hotkey" -menu "$action" || continue
                 if ! loaded; then echo "Applies when shortcuts start. Choose Manage startup to start them."; fi ;;
            5) manage_startup ;;
            6) if loaded; then check_listener || continue; else echo "Start shortcuts first to check listener permissions."; fi
               if "$tools/winch" -check-accessibility; then echo "Terminal has Accessibility access."
               else echo "For window commands, enable Terminal under Privacy & Security → $control_pane."; fi ;;
            7) if /bin/sh "$resources/update.sh"; then
                   finish "Winch updated."
                   exit 0
               fi ;;
            8) return ;;
            9) uninstall ;;
            q|Q|'') finish "Winch menu closed."; exit 0 ;;
        esac
    done
}

needs_links() {
    [ "$mode" != update ] && ! "$interactive"
}

# During preflight the running script belongs to the staged copy.
if [ "${2:-}" = --preflight ]; then
    tools=${3:?}
    app=${tools%/Contents/MacOS}
fi

if [ "$app" = /Applications/Winch.app ] && [ -d "$HOME/Applications/Winch.app" ]; then
    echo "You already have Winch in ~/Applications. Replace that copy with this one and open it there to keep your links and shortcuts."
    exit 1
fi

if [ "${2:-}" = --preflight ]; then
    if needs_links; then check_links; fi
    exit 0
fi

uses_override=false
case "$(sw_vers -productVersion)" in
    26|26.*) control_pane="Accessibility" ;;
    27|27.[012]|27.[012].*) control_pane="Device Control and Data Access" ;;
    *) control_pane="System & App Protection Override"; uses_override=true ;;
esac

# Terminal prints a login banner and the command path when opening the app.
if [ "$mode" = finder ] && "$interactive" && [ "${TERM:-dumb}" != dumb ]; then
    printf '\033[H\033[2J'
fi
version=$("$tools/winch" -version)
version=${version#winch }
heading "Winch $version  ·  Command-line window manager for macOS"
if [ "$mode" = development ]; then
    status=$("$tools/winch-hotkey" -status)
    if [ "$status" != unloaded ]; then
        # -restart validates the agent's own config before restarting it.
        "$tools/winch-hotkey" -restart
        # Allow for launchd throttling and validation of every binding.
        wait_for_listener 15
        if [ "$status" != active ]; then
            echo "Could not confirm the new listener is active ($status)." >&2
            exit 1
        fi
    fi
    echo "winch-hotkey: $status"
    link_tools
    link_extras
    points_to "$manager" "$resources/Setup.command"
    points_to "$manual" "$resources/winch.1"
    points_to "$completion" "$resources/_winch"
    if [ -f "$state/setup" ]; then record_setup; fi
    exit 0
fi

if ! "$interactive"; then
    if needs_links; then link_tools; fi
    refresh_install
    link_extras
    if [ "$mode" != update ]; then echo "Open Winch.app to configure shortcuts and terminal commands."; fi
    exit 0
fi

mkdir -p "$state"
if [ "$mode" = manage ]; then
    manage
elif [ "$mode" = finder ] && [ -f "$state/setup" ]; then
    refresh_install
    link_extras
    manage
fi
echo "Press Return to accept a suggested answer."
heading "Command-line tools"
echo "The shortcuts work with or without terminal commands."
if all_linked || { ask "Link winch, winch-switch, winch-hotkey and winch-manage in ~/.local/bin?" '[Y/n]' && link_tools; }; then
    link_extras
    configure_shell
    echo "Terminal needs separate permission if you run window commands there."
fi
if ! configure_shortcuts; then
    echo "Keyboard shortcut setup didn’t finish. See the error above."
    manage
    exit 1
fi
first_setup=false
if [ ! -f "$state/setup" ]; then first_setup=true; fi
record_setup
printf '\nOpen Winch.app again to manage your installation.\n'
echo "Documentation: https://winch.terminal.se/docs.html"
finish "Winch setup complete."
if "$first_setup" && "$interactive"; then
    if [ "$mode" = finder ]; then
        # Terminal appends "; exit" to .command launches. Keep this window
        # usable without writing a profile or requiring permanent CLI links.
        show_examples winch
        shell=${SHELL:-/bin/zsh}
        case "$shell" in
            /*) if [ ! -x "$shell" ]; then shell=/bin/zsh; fi ;;
            *) shell=/bin/zsh ;;
        esac
        exec 3<&-
        PATH="$tools:$PATH" exec "$shell" -i
    elif all_linked; then
        case ":$PATH:" in
            *":$dest:"*) show_examples winch ;;
            *) show_examples '~/.local/bin/winch' ;;
        esac
    fi
fi
