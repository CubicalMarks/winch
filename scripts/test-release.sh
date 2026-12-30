#!/bin/sh
set -eu

scripts="$PWD/scripts"
release="$PWD/build/release"
version=$(cat VERSION)
if RELEASE_TAG="v${version}9" /bin/sh scripts/version.sh >/dev/null 2>&1; then
    echo "Packaging accepted a mismatched release tag" >&2
    exit 1
fi
cd "$release"
shasum -a 256 -c SHA256SUMS
stage=$(mktemp -d)
stage=$(cd "$stage" && pwd -P)
trap 'rm -rf "$stage"' EXIT
export HOME="$stage/test home"
export PATH="$stage:$PATH"
export archive=winch-macos-arm64.zip
export fixture="$stage/$archive"
dest="$HOME/.local/bin"
cp "$archive" "$fixture"
ditto -x -k "$archive" "$stage/expected"

# Check the actual standalone tools before creating any config or login job.
contents="$stage/expected/Winch.app/Contents"
# Reinstall managed completions, but preserve local replacements.
prefix="$stage/source install"
link="$prefix/share/zsh/site-functions/_winch"
install_tools() { /bin/sh "$scripts/install-binaries.sh" "$contents/MacOS" "$prefix"; }
mkdir -p "${link%/*}"
chmod 700 "${link%/*}"
install_tools
test "$(stat -f %Lp "${link%/*}")" = 700
echo stale > "$link"
install_tools
cmp "$scripts/../completions/_winch" "$link"
unlink "$link"
echo custom > "$link"
install_tools
grep -qx custom "$link"
unlink "$link"
ln -s missing "$link"
install_tools
test "$(readlink "$link")" = missing

# Standalone options must stop completion before asking zsh for more flags.
/bin/zsh -fc '
    _arguments() { exit 1 }
    words=(winch-switch -request-preview-access "")
    CURRENT=3
    source "$1"
    words=(winch swap -help "")
    CURRENT=4
    source "$1"
    exit 0
' test "$contents/Resources/_winch"

for key in CFBundleVersion CFBundleShortVersionString; do
    test "$(plutil -extract "$key" raw "$contents/Info.plist")" = "$version"
done
for tool in winch winch-switch winch-hotkey; do
    binary="$contents/MacOS/$tool"
    test "$("$binary" -version)" = "$tool $version"
    "$binary" -help | grep -Fxq "$tool $version"
    "$binary" -help | awk 'length > 76 { print "Help exceeds terminal width: " $0; exit 1 }'
    test "$("$binary" --version)" = "$tool $version"
done

# Redirect the system-wide app probe only in the temporary installer copy.
# A developer's installed Winch must not affect the test or be modified by it.
export system_app="$stage/System Applications/Winch.app"
sed 's|\[ -d /Applications/Winch.app \]|[ -d "$system_app" ]|' install.sh > "$stage/install.sh"
cd "$stage"

cat > "$stage/curl" <<'EOF'
#!/bin/sh
set -eu
[ "$7" = "https://github.com/CubicalMarks/winch/releases/download/$RELEASE_TAG/$archive" ]
[ "$5" = -o ]
cp "$fixture" "$6"
if [ -d "$HOME/previous.app" ]; then mv "$HOME/previous.app" "$HOME/Applications/Winch.app"; fi
EOF
cat > "$stage/lsregister" <<'EOF'
#!/bin/sh
set -eu
[ "$1" = -f ] && [ "$2" = "$HOME/Applications/Winch.app" ]
touch "$HOME/registered"
EOF
# No real launchd jobs participate, even with an active Winch on the host.
printf '#!/bin/sh\nexit 1\n' > "$stage/launchctl"
chmod +x "$stage/curl" "$stage/lsregister" "$stage/launchctl"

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

mkdir -p "$system_app"
if /bin/sh < install.sh > "$stage/log" 2>&1; then exit 1; fi
grep -q 'Winch is installed in /Applications' "$stage/log"
test ! -e "$HOME/Applications/Winch.app"
rmdir "$system_app"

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
    cat install.sh | /bin/sh -s -- --no-setup
    for product in winch winch-switch winch-hotkey; do
        test -x "$dest/$product"
        test "$(readlink "$dest/$product")" = "$HOME/Applications/Winch.app/Contents/MacOS/$product"
        cmp "$stage/expected/Winch.app/Contents/MacOS/$product" "$dest/$product"
    done
    test -L "$HOME/.local/share/man/man1/winch.1"
    cmp "$scripts/../docs/winch.1" "$HOME/.local/share/man/man1/winch.1"
    completion="$HOME/.local/share/zsh/site-functions/_winch"
    test -L "$completion"
    cmp "$scripts/../completions/_winch" "$completion"
    /bin/zsh -fn "$completion"
    test -f "$HOME/registered"
    codesign --verify --deep --strict "$HOME/Applications/Winch.app"
    "$dest/winch" -help >/dev/null
    "$dest/winch-switch" -help >/dev/null
    "$dest/winch-hotkey" -help >/dev/null
}

# Existing apps and links with unrelated targets must survive an install.
mkdir -p "$HOME/Applications/Winch.app" "$dest"
touch "$HOME/Applications/Winch.app/unrelated"
if /bin/sh < install.sh > "$stage/log" 2>&1; then exit 1; fi
test -f "$HOME/Applications/Winch.app/unrelated"
mv "$HOME/Applications/Winch.app" "$stage/unrelated"
ln -s "$stage/unrelated/unrelated" "$dest/winch"
if /bin/sh < install.sh > "$stage/log" 2>&1; then exit 1; fi
test -L "$dest/winch"
test ! -e "$HOME/Applications/Winch.app"
unlink "$dest/winch"

echo "unrelated" > "$dest/winch"
if /bin/sh -s -- --no-setup < install.sh > "$stage/log" 2>&1; then exit 1; fi
grep -qx unrelated "$dest/winch"
test ! -e "$HOME/Applications/Winch.app"
unlink "$dest/winch"

check_install
check_install
mkdir -p "$HOME/.config/winch"
config="$HOME/.config/winch/hotkeys.conf"
echo "user settings" > "$config"
for product in winch winch-switch winch-hotkey; do
    unlink "$dest/$product"
    cp "$stage/expected/Winch.app/Contents/MacOS/$product" "$dest/$product"
done

printf 'corrupt' >> "$fixture"
if cat install.sh | /bin/sh > "$stage/log" 2>&1; then
    echo "Installer accepted a corrupted archive" >&2
    exit 1
fi
grep -q FAILED "$stage/log"
for product in winch winch-switch winch-hotkey; do
    test ! -L "$dest/$product"
    cmp "$stage/expected/Winch.app/Contents/MacOS/$product" "$dest/$product"
done

cp "$release/$archive" "$fixture"
# Even identically signed standalone tools belong to the user.
if /bin/sh -s -- --no-setup < install.sh > "$stage/log" 2>&1; then exit 1; fi
grep -Fq "Keeping $dest/winch." "$stage/log"
for product in winch winch-switch winch-hotkey; do
    test ! -L "$dest/$product"
    cmp "$stage/expected/Winch.app/Contents/MacOS/$product" "$dest/$product"
    unlink "$dest/$product"
done
# Another installer restores the app during download. Preserve the link opt-out.
mv "$HOME/Applications/Winch.app" "$HOME/previous.app"
/bin/sh < install.sh
test ! -L "$dest/winch"
check_install
grep -qx "user settings" "$config"
PATH="$stage/x86:$PATH" translated=1 /bin/sh < install.sh
/usr/bin/python3 -B "$scripts/test-onboarding.py" "$stage"
echo "Release installation tests passed"
