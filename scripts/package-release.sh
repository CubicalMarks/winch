#!/bin/sh
set -eu

version=$(/bin/sh scripts/version.sh)
out=${2:-build/release}
team=${4:-}
identity=-
if [ "$out" = --install-app ]; then
    out=${3:?}
    identity=${CODESIGN_IDENTITY:-$(git config --get winch.signingIdentity || true)}
    if [ -z "$identity" ] || [ "$identity" = - ]; then
        echo "Set CODESIGN_IDENTITY or winch.signingIdentity to a signing identity in your keychain." >&2
        exit 1
    fi
    revision=$(git rev-parse --short HEAD)
    development="$version-dev+$revision"
    if [ "$("$1/winch" -version)" != "winch $development" ]; then
        echo "Expected a development build of Winch $development." >&2
        exit 1
    fi
fi
mkdir -p "$out"
out=$(cd "$out" && pwd -P)
stage=$(mktemp -d "$out/.package.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/bin/Winch.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp scripts/Winch-Info.plist "$app/Contents/Info.plist"
plutil -insert CFBundleVersion -string "$version" "$app/Contents/Info.plist"
plutil -insert CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"

icons="$stage/Winch.iconset"
mkdir "$icons"
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        pixels=$((size * scale))
        suffix=''
        if [ "$scale" = 2 ]; then suffix='@2x'; fi
        sips -z "$pixels" "$pixels" website/mark.png --out "$icons/icon_${size}x$size$suffix.png" >/dev/null
    done
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/Winch.icns"

resources="$app/Contents/Resources"
install -m 755 scripts/Setup.command "$resources/"
install -m 644 docs/winch.1 completions/_winch "$resources/"
cp scripts/install-agent.sh scripts/update.sh scripts/install-app.sh docs/examples/hotkeys.conf docs/examples/io.github.cubicalmarks.winch-hotkey.plist "$resources/"

# Seal the app only after signing all nested tools.
for product in winch winch-switch winch-hotkey WinchLauncher; do
    binary="$app/Contents/MacOS/$product"
    target="$binary"
    identifier="io.github.cubicalmarks.$product"
    if [ "$product" = WinchLauncher ]; then
        identifier=io.github.cubicalmarks.winch-hotkey
        target="$app"
    fi
    install -m 755 "$1/$product" "$binary"
    if [ "$(lipo -archs "$binary")" != arm64 ]; then
        echo "Expected an arm64-only build of $product" >&2
        exit 1
    fi
    if [ -n "$team" ]; then
        codesign --force --sign "$3" --options runtime --timestamp \
            --identifier "$identifier" "$target"
        codesign --verify --strict --all-architectures \
            -R="anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"$team\" and identifier \"$identifier\"" "$target"
    else
        codesign --force --sign "$identity" --timestamp=none --identifier "$identifier" "$target"
        codesign --verify --strict --all-architectures "$target"
    fi
done

codesign --verify --deep --strict "$app"
if [ "${2:-}" = --install-app ]; then
    . scripts/install-app.sh
    replace_app "$out/Winch.app" development "$development" "$stage"
    exit 0
fi

archive=winch-macos-arm64.zip
ditto -c -k --norsrc "$stage/bin" "$stage/$archive"
(cd "$stage" && shasum -a 256 "$archive" > SHA256SUMS)
read -r digest _ < "$stage/SHA256SUMS"
/bin/sh scripts/render-installer.sh "$digest" "$team" "$stage/install.sh"
mv "$stage/$archive" "$stage/install.sh" "$stage/SHA256SUMS" "$out/"
echo "Packaged Winch $RELEASE_TAG in $out"
