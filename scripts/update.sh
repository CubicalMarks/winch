#!/bin/sh
# Only a completed replacement exits 0. Otherwise return to the existing menu.
set -eu

newer_version() {
    awk -v candidate="$1" -v current="$2" 'BEGIN {
        split(candidate, a, "[.]")
        split(current, b, "[.]")
        for (i = 1; i <= 3; i++) {
            if (a[i] > b[i]) exit 0
            if (a[i] < b[i]) exit 1
        }
        exit 1
    }'
}

resources=$(dirname "$(realpath "$0")")
app=$(cd "$resources/../.." && pwd -P)
installed=$("$app/Contents/MacOS/winch" -version)
installed=${installed#winch }
repo=https://github.com/CubicalMarks/winch
printf '\nChecking for updates...\n'
release=$(curl -q -fsS --proto '=https' --max-time 15 -o /dev/null -w '%{redirect_url}' "$repo/releases/latest")
tag=${release#"$repo/releases/tag/"}
if [ "$release" != "$repo/releases/tag/$tag" ] ||
    ! printf '%s\n' "$tag" | awk 'NR != 1 || !/^v[0-9]+[.][0-9]+[.][0-9]+$/ { exit 1 }'; then
    echo "Could not identify the latest stable Winch release." >&2
    exit 1
fi
latest=${tag#v}
printf '\n  Installed   %s\n  Latest      %s\n\n' "$installed" "$latest"
available=false
case "$installed" in
    "$latest") echo "  Winch is up to date." ;;
    "$latest"-dev*) echo "  Keeping your development build." ;;
    *)
        if newer_version "$latest" "${installed%%-dev*}"; then
            available=true
        else
            echo "  Your installed version is newer than the latest release."
        fi ;;
esac
while :; do
    echo
    if "$available"; then echo "  1  Update Winch"; fi
    printf '  N  View release notes\n  Q  Back\n\nChoose an option: '
    IFS= read -r choice <&3 || exit 1
    case "$choice" in
        1) if "$available"; then break; fi ;;
        n|N) open "$release" || echo "$release" ;;
        q|Q|'') exit 1 ;;
    esac
done

# Trust only a Developer ID release signed by the installed app's team.
team=$(codesign -dv "$app" 2>&1 | sed -n 's/^TeamIdentifier=//p')
if ! printf '%s\n' "$team" | grep -Eq '^[A-Z0-9]{10}$'; then
    echo "Cannot verify the installed signing team. Update manually using the disk image." >&2
    exit 1
fi
if [ ! -w "${app%/*}" ]; then
    echo "Cannot write to ${app%/*}. Use the disk image to update Winch." >&2
    exit 1
fi
checksums=$(curl -q -fsSL --proto '=https' --max-time 30 "$repo/releases/download/$tag/SHA256SUMS")
digest=$(printf '%s\n' "$checksums" | awk '$2 == "winch-macos-arm64.zip" { print $1 }')
if [ "${#digest}" != 64 ] || ! printf '%s\n' "$digest" | grep -Eq '^[0-9a-f]{64}$'; then
    echo "Missing or invalid Winch archive checksum." >&2
    exit 1
fi
. "$resources/install-app.sh"
install_app "$app" update "$tag" "$digest" "$team" "$installed"
