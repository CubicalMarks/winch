#!/bin/sh
set -eu

case "$RELEASE_TAG" in
    ''|*[!a-zA-Z0-9._-]*) echo "Invalid release tag" >&2; exit 1 ;;
esac
out=${2:-build/release}
team=${4:-}
mkdir -p "$out"
stage=$(mktemp -d "$out/.package.XXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/bin"
for product in winch winch-switch winch-hotkey; do
    binary="$stage/bin/$product"
    install -m 755 "$1/$product" "$binary"
    if [ "$(lipo -archs "$binary")" != arm64 ]; then
        echo "Expected an arm64-only build of $product" >&2
        exit 1
    fi
    if [ -n "$team" ]; then
        codesign --force --sign "$3" --options runtime --timestamp \
            --identifier "io.github.cubicalmarks.$product" "$binary"
        codesign --verify --strict --all-architectures \
            -R="anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"$team\" and identifier \"io.github.cubicalmarks.$product\"" "$binary"
    else
        codesign --force --sign - --identifier "io.github.cubicalmarks.$product" "$binary"
        codesign --verify --strict --all-architectures "$binary"
    fi
done

archive=winch-macos-arm64.zip
ditto -c -k --norsrc "$stage/bin" "$stage/$archive"
(cd "$stage" && shasum -a 256 "$archive" > SHA256SUMS)
read -r digest _ < "$stage/SHA256SUMS"
sed -e "s/@TAG@/$RELEASE_TAG/g" -e "s/@SHA256@/$digest/g" -e "s/@TEAM@/$team/g" \
    scripts/install.sh.in > "$stage/install.sh"
/bin/sh -n "$stage/install.sh"
mv "$stage/$archive" "$stage/install.sh" "$stage/SHA256SUMS" "$out/"
echo "Packaged Winch $RELEASE_TAG in $out"
