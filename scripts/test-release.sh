#!/bin/sh
set -eu

cd build/release
shasum -a 256 -c SHA256SUMS
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
export HOME="$stage/test home"
export PATH="$stage:$PATH"
export archive=winch-macos-arm64.zip
export fixture="$stage/$archive"
dest="$HOME/.local/bin"
cp "$archive" "$fixture"
ditto -x -k "$archive" "$stage/expected"

# Exercise the generated script unchanged, substituting only the HTTPS download.
cat > "$stage/curl" <<'EOF'
#!/bin/sh
set -eu
[ "$7" = "https://github.com/CubicalMarks/winch/releases/download/$RELEASE_TAG/$archive" ]
[ "$5" = -o ]
cp "$fixture" "$6"
EOF
chmod +x "$stage/curl"

# Simulate Intel and Rosetta without changing the host shell.
mkdir "$stage/x86"
cat > "$stage/x86/uname" <<'EOF'
#!/bin/sh
case "$1" in
    -m) echo x86_64 ;;
    *) /usr/bin/uname "$@" ;;
esac
EOF
cat > "$stage/x86/sysctl" <<'EOF'
#!/bin/sh
echo "$translated"
EOF
chmod +x "$stage/x86/uname" "$stage/x86/sysctl"
if PATH="$stage/x86:$PATH" translated=0 /bin/sh < install.sh > "$stage/log" 2>&1; then
    echo "Installer accepted Intel hardware" >&2
    exit 1
fi
grep -q 'requires Apple Silicon' "$stage/log"
test ! -e "$dest"

# An installer configured for Developer ID must reject an ad-hoc signature
# even when the archive matches the embedded checksum.
sed "s/^    team=''/    team='TESTTEAM01'/" install.sh > "$stage/distribution.sh"
if /bin/sh "$stage/distribution.sh" > "$stage/log" 2>&1; then
    echo "Distribution installer accepted an ad-hoc build" >&2
    exit 1
fi
grep -q 'code failed to satisfy' "$stage/log"
test ! -e "$dest"

check_install() {
    cat install.sh | /bin/sh
    for product in winch winch-switch winch-hotkey; do
        test -x "$dest/$product"
        cmp "$stage/expected/$product" "$dest/$product"
    done
    "$dest/winch-hotkey" -help >/dev/null
}

check_install
check_install
mkdir -p "$HOME/.config/winch"
config="$HOME/.config/winch/hotkeys.conf"
echo "user settings" > "$config"
for product in winch winch-switch winch-hotkey; do
    echo "old version" > "$dest/$product"
done

printf 'corrupt' >> "$fixture"
if cat install.sh | /bin/sh > "$stage/log" 2>&1; then
    echo "Installer accepted a corrupted archive" >&2
    exit 1
fi
grep -q FAILED "$stage/log"
for product in winch winch-switch winch-hotkey; do
    grep -qx "old version" "$dest/$product"
done

cp "$archive" "$fixture"
check_install
grep -qx "user settings" "$config"
PATH="$stage/x86:$PATH" translated=1 /bin/sh < install.sh
echo "Release installation tests passed"
