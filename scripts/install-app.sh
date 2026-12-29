install_app() (
    set -eu
    app=$1
    mode=$2
    tag=$3
    digest=$4
    team=$5
    installed=${6:-}  # Version shown by the interactive updater.

    label=io.github.cubicalmarks.winch-hotkey
    archive=winch-macos-arm64.zip
    url="https://github.com/CubicalMarks/winch/releases/download/$tag/$archive"
    mkdir -p "${app%/*}"
    # Keep both renames on the destination volume.
    stage=$(mktemp -d "${app%/*}/.winch-stage.XXXXXXXX")
    trap 'rm -rf "$stage"' EXIT
    echo "Downloading Winch $tag..."
    curl -q -fsSL --proto '=https' -o "$stage/$archive" "$url"
    (cd "$stage" && printf '%s  %s\n' "$digest" "$archive" | shasum -a 256 -c -)
    ditto -x -k "$stage/$archive" "$stage/bin"

    incoming="$stage/bin/Winch.app"

    codesign --verify --deep --strict "$incoming"
    for product in winch winch-switch winch-hotkey WinchLauncher; do
        binary="$incoming/Contents/MacOS/$product"
        if [ ! -f "$binary" ] || [ ! -x "$binary" ] || [ -L "$binary" ]; then
            echo "Invalid or missing executable: $product" >&2
            exit 1
        fi
        if [ -n "$team" ]; then
            target="$binary"
            identifier="io.github.cubicalmarks.$product"
            if [ "$product" = WinchLauncher ]; then target="$incoming"; identifier="$label"; fi
            codesign --verify --strict --all-architectures \
                -R="anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"$team\" and identifier \"$identifier\"" "$target"
        fi
    done

    replace_app "$app" "$mode" "$tag" "$stage" "$installed"
)

# Downloads and local builds both stage a verified bundle beside the destination.
replace_app() {
    set -eu
    app=$1
    mode=$2
    tag=$3
    stage=$4
    installed=${5:-}
    incoming="$stage/bin/Winch.app"
    tools="$app/Contents/MacOS"
    label=io.github.cubicalmarks.winch-hotkey

    # Reserve the destination before inspecting it. Never take over an
    # interrupted install's backup, even when the app itself is absent.
    backup="${app%/*}/.${app##*/}.winch-update"
    if ! mkdir -m 700 "$backup"; then
        echo "Cannot reserve $backup. Check for an active or interrupted Winch installation." >&2
        exit 1
    fi
    # Keep the old bundle outside the disposable download directory until
    # setup has succeeded, including any reload of the existing login agent.
    restore() {
        trap '' HUP INT TERM
        if [ -d "$backup/Winch.app" ]; then
            echo "Installation failed. Restoring Winch from $backup." >&2
            if [ -e "$app" ]; then mv "$app" "$stage/failed.app"; fi
            mv "$backup/Winch.app" "$app"
            if launchctl print "gui/$(id -u)/$label" >/dev/null 2>&1; then
                # Releases before 0.6 used -reload for a full restart.
                if "$tools/winch-hotkey" -help | grep -q -- '-restart'; then restart=-restart; else restart=-reload; fi
                "$tools/winch-hotkey" "$restart" || echo "Check your shortcut configuration." >&2
            fi
        fi
        rmdir "$backup"
        rm -rf "$stage"
    }
    trap restore EXIT
    trap 'exit 1' HUP INT TERM

    if [ -L "$app" ] || { [ -e "$app" ] && [ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" != "$label" ]; }; then
        echo "Refusing to replace an unrelated app at $app" >&2
        exit 1
    fi

    if [ -d "$app" ] && [ "$mode" = auto ]; then mode=update; fi
    # Check mandatory links before replacing the app. Interactive setup can
    # skip them, and ordinary updates preserve a previous opt-out.
    /bin/sh "$incoming/Contents/Resources/Setup.command" "$mode" --preflight "$tools"

    if [ "$mode" = update ]; then
        # Another manager may have replaced the app while the menu was open.
        if [ -n "$installed" ] && [ "$("$tools/winch" -version)" != "winch $installed" ]; then
            echo "The installed version changed. Reopen Winch to check again." >&2
            exit 1
        fi
        expected=${tag#v}
        if [ "$(plutil -extract CFBundleShortVersionString raw "$incoming/Contents/Info.plist")" != "${expected%-local}" ]; then
            echo "Downloaded app does not match $tag." >&2
            exit 1
        fi
    fi

    if [ -e "$app" ]; then mv "$app" "$backup/Winch.app"; fi
    mv "$incoming" "$app"
    # Register the app before launchd reads AssociatedBundleIdentifiers.
    PATH="$PATH:/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support" \
        lsregister -f "$app" || echo "Could not register Winch.app with Launch Services." >&2
    /bin/sh "$app/Contents/Resources/Setup.command" "$mode"
    trap - EXIT HUP INT TERM
    rm -rf "$backup" "$stage"
    echo "Installed Winch $tag in $app."
}
