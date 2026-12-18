#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
if ! awk 'NR != 1 || !/^(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9][0-9]*)$/ { exit 1 } END { if (!NR) exit 1 }' VERSION; then
    echo "Expected VERSION to contain a single X.Y.Z version." >&2
    exit 1
fi

version=$(cat VERSION)

# Packaging accepts only the matching release or its local rehearsal.
if [ "$#" -eq 0 ]; then
    case "${RELEASE_TAG:-}" in
        "v$version"|"v$version-local") printf '%s\n' "$version" ;;
        *) echo "RELEASE_TAG must match VERSION (v$version)." >&2; exit 1 ;;
    esac
    exit 0
fi

# Embed the revision at build time so installed tools never need Git.
revision=$(git rev-parse --short HEAD 2>/dev/null || true)
if [ -n "$revision" ]; then revision="+$revision"; fi
source="let baseVersion = \"$version\"
let developmentVersion = \"$version-dev$revision\""
if [ ! -f "$1" ] || [ "$(cat "$1")" != "$source" ]; then
    printf '%s\n' "$source" > "$1"
fi
