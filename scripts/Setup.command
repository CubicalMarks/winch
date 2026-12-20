#!/bin/sh
set -eu
resources=$(cd "$(dirname "$0")" && pwd -P)
app=$(cd "$resources/../.." && pwd -P)
tools="$app/Contents/MacOS"
dest="${HOME:?}/.local/bin"
manual="$HOME/.local/share/man/man1/winch.1"
label=io.github.cubicalmarks.winch-hotkey
agent="$HOME/Library/LaunchAgents/$label.plist"
service="gui/$(id -u)/$label"
state="$HOME/.local/state/winch"
mode=${1:-finder}
build=$(codesign -dv --verbose=4 "$app" 2>&1 | sed -n 's/^CDHash=//p')
record_setup() {
    mkdir -p "$state"
    printf '%s\n' "$build" > "$state/setup"
}
interactive=false
if [ "$mode" != --no-setup ] && [ -t 1 ] && ( : </dev/tty ) 2>/dev/null; then
    exec 3</dev/tty
    interactive=true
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

configure_path() {
    case ":${PATH}:" in *":$dest:"*) return ;; esac
    line='export PATH="$HOME/.local/bin:$PATH"'
    profile=''
    case "${SHELL:-}" in
        */zsh) profile="${ZDOTDIR:-$HOME}/.zshrc" ;;
        */bash)
            profile="$HOME/.bash_profile"
            for file in .bash_profile .bash_login .profile; do
                if [ -f "$HOME/$file" ]; then profile="$HOME/$file"; break; fi
            done ;;
    esac
    echo
    echo "Your shell needs ~/.local/bin on PATH to find Winch."
    if [ -n "$profile" ] && [ -f "$profile" ] && grep -Fqx "$line" "$profile"; then
        echo "Already configured. Open a new terminal to use winch."
        return
    fi
    if [ -n "$profile" ] && [ ! -L "$profile" ] && [ ! -e "$profile" ]; then
        echo "Winch can create $profile for you."
    fi
    if [ -n "$profile" ] && [ ! -L "$profile" ] && ask "Add ~/.local/bin to PATH in $profile?" '[Y/n]'; then
        if printf '\n%s\n' "$line" >> "$profile"; then
            echo "Configured $profile. Open a new terminal to use winch."
            return
        fi
    fi
    echo "For zsh or bash, run this in the current terminal:"
    echo "  $line"
}

select_config() {
    config=$("$tools/winch-hotkey" -config-path)
}

products="winch winch-switch winch-hotkey"

linked() {
    [ -L "$dest/$1" ] && [ "$(readlink "$dest/$1")" = "$tools/$1" ]
}

all_linked() {
    for product in $products; do linked "$product" || return 1; done
}

manual_linked() {
    [ -L "$manual" ] && [ "$(readlink "$manual")" = "$resources/winch.1" ]
}

link_manual() {
    manual_linked && return 0
    if [ -e "$manual" ] || [ -L "$manual" ]; then
        echo "Keeping existing manual at $manual." >&2
    elif ! mkdir -p "${manual%/*}" || ! ln -sh "$resources/winch.1" "$manual"; then
        echo "Could not link the Winch manual at $manual." >&2
    fi
}

check_links() {
    for product in $products; do
        linked "$product" && continue
        path="$dest/$product"
        if [ -e "$path" ] || [ -L "$path" ]; then
            echo "Keeping $path. Resolve the name conflict and run setup again." >&2
            return 1
        fi
    done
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

check_listener() {
    remaining=60
    started=false
    while :; do
        status=$("$tools/winch-hotkey" -status) || break
        if [ "$status" = active ]; then
            echo "  ✓ Accessibility granted and keyboard shortcuts active."
            if cmp -s "$config" "$resources/hotkeys.conf"; then echo "Try ⌘ Tab to switch windows."; fi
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
        if [ "$remaining" -eq 60 ]; then
            echo "Waiting for shortcuts. Allow Winch under System Settings → Privacy & Security"
            echo "→ Accessibility and, if requested, Input Monitoring."
            echo "Setup continues automatically. Press Return to finish without waiting."
        fi
        # A permission change may terminate the job. A plain kickstart leaves
        # an already running listener alone, even if it started since our check.
        if [ "$remaining" -eq 0 ]; then break; fi
        if [ "$status" = stopped ] && [ "$remaining" -le 58 ]; then
            if "$started"; then break; fi
            started=true
            launchctl kickstart "$service" || break
        fi
        if IFS= read -r -t 1 answer <&3; then
            remaining=0
        else
            remaining=$((remaining - 1))
        fi
    done
    if [ "$status" = waiting-permission ]; then
        echo "Winch will keep waiting for permission after setup closes."
    else
        echo "Setup couldn’t confirm shortcut status. If shortcuts work, you’re all set."
        echo "Otherwise, grant access and open Winch.app to reload shortcuts."
    fi
    log=$(plutil -extract StandardErrorPath raw "$agent" 2>/dev/null || true)
    if [ -n "$log" ]; then echo "Listener log: $log"; fi
}

offer_shortcuts() {
    echo "  ⌘ Tab       Switch windows across Spaces (replaces the Mac app switcher)"
    echo "  ⌥ Tab       Switch windows on active Spaces"
    echo "  ⌃ ⌘ arrows  Focus windows"
    echo "  ⌃ ⌥ arrows  Move windows"
    echo "  Fn ⌃ arrows Resize windows (overrides macOS tiling)"
    echo "  ⌃ ⌥ 1/2/3   Snap left, center or right"
    echo "  ⌃ ⌥ C       Center without resizing"
    echo "  ⌃ ⌥ Return  Fill the display"
    echo "  ⌃ ⌥ ⌫       Undo"
    echo "  ⌃ ⌥ Z       Toggle Zen (press again to restore)"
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
    if linked winch; then link_manual; fi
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
    if ! loaded || "$tools/winch-hotkey" -reload; then
        if [ -f "$state/setup" ]; then record_setup; fi
        if "$restored" && loaded; then check_listener; fi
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
    echo "Winch runs commands from your config. Allow Accessibility when prompted."
    echo "The switcher asks for Screen Recording for thumbnails on first use."
    if loaded; then
        "$tools/winch-hotkey" -reload || return 1
    elif ask "Start winch-hotkey now and at login?" '[Y/n]'; then
        start_listener || return 1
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
        if start_listener; then check_listener; fi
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
    if manual_linked; then unlink "$manual"; fi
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
        printf '\n  1  Edit shortcuts\n  2  Reload shortcuts\n  3  Manage startup\n  4  Check permissions\n  5  Run setup again\n  6  Uninstall\n  Q  Quit\n\nChoose an option: '
        IFS= read -r choice <&3 || exit 0
        case "$choice" in
            1) select_config || continue
               if [ -f "$config" ]; then open -e "$config"; else configure_shortcuts || continue; fi ;;
            2) if "$tools/winch-hotkey" -reload; then check_listener; fi ;;
            3) manage_startup ;;
            4) if loaded; then check_listener; else echo "Start shortcuts first to check listener permissions."; fi
               if "$tools/winch" -check-accessibility; then echo "Terminal has Accessibility access."
               else echo "Terminal needs Accessibility for window commands."; fi ;;
            5) return ;;
            6) uninstall ;;
            q|Q|'') finish "Winch menu closed."; exit 0 ;;
        esac
    done
}

needs_links() {
    [ "$mode" != update ] && ! "$interactive"
}

if [ "${2:-}" = --preflight ]; then
    tools=${3:?}
    if needs_links; then check_links; fi
    exit 0
fi

if [ "$app" = /Applications/Winch.app ] && [ -d "$HOME/Applications/Winch.app" ]; then
    echo "You already have Winch in ~/Applications. Replace that copy with this one and open it there to keep your links and shortcuts."
    exit 1
fi

version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
heading "Winch $version  ·  Keyboard-driven window management for macOS"
if [ "$mode" = update ] || [ "$mode" = --no-setup ] || ! "$interactive"; then
    if needs_links; then link_tools; fi
    refresh_install
    echo "Open Winch.app to configure shortcuts and terminal commands."
    exit 0
fi

mkdir -p "$state"
if [ "$mode" = finder ] && [ -f "$state/setup" ]; then
    refresh_install
    manage
fi
echo "Press Return to accept a suggested answer."
heading "Command-line tools"
echo "The shortcuts work with or without terminal commands."
if all_linked || { ask "Link winch, winch-switch and winch-hotkey in ~/.local/bin?" '[Y/n]' && link_tools; }; then
    link_manual
    configure_path
    echo "When using window commands from Terminal, allow it Accessibility access if prompted."
fi
if ! configure_shortcuts; then
    echo "Check the shortcut error above. You can edit the file and reload it here."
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
