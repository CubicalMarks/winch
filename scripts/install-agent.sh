#!/bin/sh
set -eu

tools="$1/bin"
search_path="$tools"
label=io.github.cubicalmarks.winch-hotkey
agent_dir="$HOME/Library/LaunchAgents"
agent="$agent_dir/$label.plist"
template="docs/examples/$label.plist"
if [ -n "${2:-}" ]; then
    tools="$2/Contents/MacOS"
    template="$2/Contents/Resources/$label.plist"
    search_path="$tools:$search_path"
fi
binary="$tools/winch-hotkey"
domain="gui/$(id -u)"
service="$domain/$label"

plist="$agent"
mkdir -p "$agent_dir"
if [ ! -e "$agent" ] && [ ! -L "$agent" ]; then
    case "${XDG_STATE_HOME:-}" in
        /*) state_home="$XDG_STATE_HOME" ;;
        *) state_home="$HOME/.local/state" ;;
    esac
    log_dir="$state_home/winch"
    mkdir -p "$log_dir"

    temporary_agent=$(mktemp "$agent_dir/.$label.XXXXXX")
    trap 'rm -f "$temporary_agent"' EXIT
    trap 'exit 1' HUP INT TERM
    # macOS 27 refuses to load quarantined plists. Copy only the template data.
    cat "$template" > "$temporary_agent"
    plutil -replace ProgramArguments -array "$temporary_agent"
    plutil -insert ProgramArguments.0 -string "$binary" "$temporary_agent"
    plutil -replace EnvironmentVariables.PATH -string "$search_path:/opt/homebrew/bin:/opt/local/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin" "$temporary_agent"
    plutil -replace StandardErrorPath -string "$log_dir/hotkey.log" "$temporary_agent"
    case "${XDG_CONFIG_HOME:-}" in
        /*) plutil -insert EnvironmentVariables.XDG_CONFIG_HOME -string "$XDG_CONFIG_HOME" "$temporary_agent" ;;
    esac
    if [ -n "${XDG_CONFIG_DIRS:-}" ]; then
        plutil -insert EnvironmentVariables.XDG_CONFIG_DIRS -string "$XDG_CONFIG_DIRS" "$temporary_agent"
    fi
    mkdir -p "$HOME/.local/state/winch"
    plutil -replace EnvironmentVariables.WINCH_READY_FILE -string "$HOME/.local/state/winch/listener.pid" "$temporary_agent"
    if [ -n "${2:-}" ]; then
        plutil -insert AssociatedBundleIdentifiers -string "$label" "$temporary_agent"
    fi
    plist="$temporary_agent"
fi

# Validate the actual launch arguments and config before touching the job.
# Existing plists belong to the user. Never replace or migrate them.
"$binary" -check-agent "$plist"
was_loaded=false
if launchctl print "$service" >/dev/null 2>&1; then
    if [ "$plist" != "$agent" ]; then
        echo "A job named $label is already loaded without a matching plist." >&2
        exit 1
    fi
    was_loaded=true
    launchctl bootout "$service"
elif [ "$plist" != "$agent" ]; then
    ln "$plist" "$agent"
fi
if ! launchctl bootstrap "$domain" "$agent"; then
    echo "Couldn’t register the Winch login agent with macOS: $agent" >&2
    if [ "$plist" != "$agent" ] && [ "$plist" -ef "$agent" ]; then unlink "$agent"; fi
    if "$was_loaded" && [ -f "$agent" ]; then
        if launchctl bootstrap "$domain" "$agent"; then
            echo "Re-registered the previous login agent." >&2
        else
            echo "Kept $agent but couldn’t start it. Choose Manage startup to retry." >&2
        fi
    fi
    exit 1
fi
printf 'LaunchAgent registered at %s\n' "$agent"
