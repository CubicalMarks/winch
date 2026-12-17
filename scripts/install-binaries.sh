#!/bin/sh
set -eu

source_dir=$1
install_dir=$2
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

install -d "$install_dir"
for product do
    install -C -m 755 "$source_dir/$product" "$install_dir/$product"
done
