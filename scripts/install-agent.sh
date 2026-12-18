#!/bin/sh
set -eu

bin_dir="$1/bin"
cli="$bin_dir/winch-hotkey"
binary="$cli"
if [ -n "${2:-}" ]; then
    binary="$2/Contents/MacOS/winch-hotkey"
fi
label=io.github.cubicalmarks.winch-hotkey
agent_dir="$HOME/Library/LaunchAgents"
agent="$agent_dir/$label.plist"
template="docs/examples/$label.plist"
if [ -n "${2:-}" ]; then
    template="$2/Contents/Resources/$label.plist"
fi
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
    cp "$template" "$temporary_agent"
    plutil -replace ProgramArguments -array "$temporary_agent"
    plutil -insert ProgramArguments.0 -string "$binary" "$temporary_agent"
    plutil -replace EnvironmentVariables.PATH -string "$bin_dir:/opt/homebrew/bin:/opt/local/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin" "$temporary_agent"
    plutil -replace StandardErrorPath -string "$log_dir/hotkey.log" "$temporary_agent"
    case "${XDG_CONFIG_HOME:-}" in
        /*) plutil -insert EnvironmentVariables.XDG_CONFIG_HOME -string "$XDG_CONFIG_HOME" "$temporary_agent" ;;
    esac
    if [ -n "${XDG_CONFIG_DIRS:-}" ]; then
        plutil -insert EnvironmentVariables.XDG_CONFIG_DIRS -string "$XDG_CONFIG_DIRS" "$temporary_agent"
    fi
    plist="$temporary_agent"
fi

plutil -lint -s "$plist"
actual_label=$(plutil -extract Label raw "$plist")
actual_binary=$(plutil -extract Program raw "$plist" 2>/dev/null || plutil -extract ProgramArguments.0 raw "$plist")
if [ "$actual_label" != "$label" ] || { [ "$actual_binary" != "$binary" ] && [ "$actual_binary" != "$cli" ] && [ ! "$actual_binary" -ef "$binary" ]; }; then
    printf 'The LaunchAgent at %s uses a different label or binary. Check its Label, Program and ProgramArguments.\n' "$plist" >&2
    exit 1
fi

# Migrate only the Winch listener, preserving custom arguments, paths and logs.
migrating=false
if [ "$binary" != "$cli" ]; then
    if [ "$plist" = "$agent" ]; then
        if [ -L "$agent" ]; then echo "Refusing to replace a linked LaunchAgent." >&2; exit 1; fi
        temporary_agent=$(mktemp "$agent_dir/.$label.XXXXXX")
        trap 'rm -f "$temporary_agent"' EXIT
        trap 'exit 1' HUP INT TERM
        cp "$agent" "$temporary_agent"
        plist="$temporary_agent"
        migrating=true
    fi
    if plutil -extract Program raw "$plist" >/dev/null 2>&1; then
        plutil -replace Program -string "$binary" "$plist"
    elif [ "$actual_binary" != "$binary" ]; then
        # plutil -replace on an array index can insert a second argument.
        plutil -remove ProgramArguments.0 "$plist"
        plutil -insert ProgramArguments.0 -string "$binary" "$plist"
    fi
    tools=$(dirname "$binary")
    search=$(plutil -extract EnvironmentVariables.PATH raw "$plist" 2>/dev/null || echo "/usr/bin:/bin:/usr/sbin:/sbin")
    if ! plutil -extract EnvironmentVariables xml1 -o - "$plist" >/dev/null 2>&1; then
        plutil -insert EnvironmentVariables -dictionary "$plist"
    fi
    case "$search" in
        "$tools":*) ;;
        *) plutil -replace EnvironmentVariables.PATH -string "$tools:$search" "$plist" ;;
    esac
    mkdir -p "$HOME/.local/state/winch"
    plutil -replace EnvironmentVariables.WINCH_READY_FILE -string "$HOME/.local/state/winch/listener.pid" "$plist"
    plutil -replace AssociatedBundleIdentifiers -string "$label" "$plist"
fi

agent_environment() {
    plutil -extract "EnvironmentVariables.$1" raw -expect string "$plist" 2>/dev/null || launchctl getenv "$1"
}

# launchd uses ProgramArguments[0] as argv[0]. The rest are the listener's CLI arguments.
argument_count=$(plutil -extract ProgramArguments raw -expect array "$plist" 2>/dev/null || printf '0')
set --
index=1
while [ "$index" -lt "$argument_count" ]; do
    argument=$(plutil -extract "ProgramArguments.$index" raw -expect string -n "$plist" && printf '.')
    argument=${argument%.}
    case "$argument" in
        -check|-help|-reload)
            printf 'The LaunchAgent must start the listener. Remove %s from ProgramArguments.\n' "$argument" >&2
            exit 1
            ;;
    esac
    set -- "$@" "$argument"
    index=$((index + 1))
done

working_dir=$(plutil -extract WorkingDirectory raw -expect string "$plist" 2>/dev/null || printf '/')
agent_home=$(agent_environment HOME || true)
agent_config_home=$(agent_environment XDG_CONFIG_HOME || true)
agent_config_dirs=$(agent_environment XDG_CONFIG_DIRS || true)
(
    cd "$working_dir"
    HOME="${agent_home:-$HOME}" XDG_CONFIG_HOME="$agent_config_home" XDG_CONFIG_DIRS="$agent_config_dirs" "$binary" "$@" -check
)

was_loaded=false
if launchctl print "$service" >/dev/null 2>&1; then was_loaded=true; fi
if "$migrating"; then
    # Keep the original inode until launchd accepts the replacement.
    previous="$temporary_agent.previous"
    ln "$agent" "$previous"
    trap 'rm -f "$temporary_agent" "$previous"' EXIT
    mv -f "$plist" "$agent"
elif [ "$plist" != "$agent" ]; then
    # Publish only after preflight, without replacing an existing agent.
    ln "$plist" "$agent"
fi

restore_plist() {
    if "$migrating"; then
        # Leave the backup available if restoration itself fails.
        trap 'rm -f "$temporary_agent"' EXIT
        mv -f "$previous" "$agent"
    elif [ "$plist" != "$agent" ] && [ "$plist" -ef "$agent" ]; then
        unlink "$agent"
    fi
}

if "$was_loaded" && ! launchctl bootout "$service"; then
    restore_plist
    exit 1
fi
if ! launchctl bootstrap "$domain" "$agent"; then
    echo "Couldn’t register the Winch login agent." >&2
    restore_plist
    if "$was_loaded" && [ -f "$agent" ]; then
        if launchctl bootstrap "$domain" "$agent"; then
            echo "Re-registered the previous login agent." >&2
        else
            echo "Restored $agent but couldn’t start it. Choose Manage startup to retry." >&2
        fi
    fi
    exit 1
fi
printf 'LaunchAgent registered at %s\n' "$agent"
