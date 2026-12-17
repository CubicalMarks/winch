#!/bin/sh
set -eu

bin_dir=$(cd "$1/bin" && pwd -P)
binary="$bin_dir/winch-hotkey"
label=io.github.cubicalmarks.winch-hotkey
agent_dir="$HOME/Library/LaunchAgents"
agent="$agent_dir/$label.plist"
template="docs/examples/$label.plist"
domain="gui/$(id -u)"
service="$domain/$label"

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
    cp "$template" "$temporary_agent"
    plutil -replace ProgramArguments -array "$temporary_agent"
    plutil -insert ProgramArguments.0 -string "$binary" "$temporary_agent"
    plutil -replace EnvironmentVariables.PATH -string "$bin_dir:/usr/bin:/bin:/usr/sbin:/sbin" "$temporary_agent"
    plutil -replace StandardErrorPath -string "$log_dir/hotkey.log" "$temporary_agent"
    case "${XDG_CONFIG_HOME:-}" in
        /*) plutil -insert EnvironmentVariables.XDG_CONFIG_HOME -string "$XDG_CONFIG_HOME" "$temporary_agent" ;;
    esac
    if [ -n "${XDG_CONFIG_DIRS:-}" ]; then
        plutil -insert EnvironmentVariables.XDG_CONFIG_DIRS -string "$XDG_CONFIG_DIRS" "$temporary_agent"
    fi
    plutil -lint -s "$temporary_agent"

    # Publish the complete file without replacing an existing agent.
    ln "$temporary_agent" "$agent"
fi

actual_label=$(plutil -extract Label raw "$agent")
actual_binary=$(plutil -extract Program raw "$agent" 2>/dev/null || plutil -extract ProgramArguments.0 raw "$agent")
if [ "$actual_label" != "$label" ] || [ "$actual_binary" != "$binary" ]; then
    printf 'The existing LaunchAgent at %s uses a different label or binary. Check its Label, Program and ProgramArguments.\n' "$agent" >&2
    exit 1
fi

if launchctl print "$service" >/dev/null 2>&1; then
    launchctl kickstart -k "$service"
else
    launchctl bootstrap "$domain" "$agent"
fi

printf 'LaunchAgent registered at %s\n' "$agent"
