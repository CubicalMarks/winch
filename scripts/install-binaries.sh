#!/bin/sh
set -eu

source_dir=$1
prefix=$2
install_dir=$prefix/bin
set -- winch winch-switch winch-hotkey

if [ -n "${CODESIGN_IDENTITY:-}" ]; then
    staged_dir=$(mktemp -d "${TMPDIR:-/tmp}/winch-sign.XXXXXX")
    trap 'rm -rf "$staged_dir"' EXIT
    trap 'exit 1' HUP INT TERM

    # Sign and verify all copies before replacing any installed executable.
    for product do
        binary="$staged_dir/$product"
        install -m 755 "$source_dir/$product" "$binary"
        codesign --force --sign "$CODESIGN_IDENTITY" --identifier "io.github.cubicalmarks.$product" \
            --timestamp=none --preserve-metadata=entitlements "$binary"
        codesign --verify --strict "$binary"
    done
    source_dir="$staged_dir"
fi

mkdir -p "$install_dir"
for product do
    install -C -m 755 "$source_dir/$product" "$install_dir/$product"
done

# Only update our own copy. Leave other completions, including dangling links, alone.
share=$(cd "$prefix" && pwd -P)/share
link="$share/zsh/site-functions/_winch"
target="$share/winch/_winch"
if [ -e "$link" ] || [ -L "$link" ]; then
    if [ "$(readlink "$link")" != "$target" ]; then
        echo "Keeping existing $link" >&2
        exit 0
    fi
fi
mkdir -p "${link%/*}" "${target%/*}"
install -C -m 644 "$(dirname "$0")/../completions/_winch" "$target"
if [ ! -L "$link" ]; then ln -sh "$target" "$link"; fi
