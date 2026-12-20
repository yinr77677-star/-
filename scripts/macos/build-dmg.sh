#!/bin/bash
# Usage: bash scripts/macos/build-dmg.sh "/path/消息桥.app" "/path/消息桥.dmg" [dmgbuild]
# Install the build dependency in a virtual environment with pip install dmgbuild==1.6.7.
set -euo pipefail

if [[ $# -lt 2 || $# -gt 3 || $1 != /*.app || $2 != /*.dmg ]]; then
    echo "Usage: $0 /absolute/path/消息桥.app /absolute/path/消息桥.dmg [dmgbuild]" >&2
    exit 2
fi
app=$1
output=$2
builder=${3:-dmgbuild}
scripts=$(cd "$(dirname "$0")" && pwd -P)
art="$scripts/../../clients/macos/Art"

if [[ ! -f "$app/Contents/Info.plist" ]]; then
    echo "Missing application metadata in $app" >&2
    exit 1
fi
if [[ -L "$output" || -d "$output" || "$output" == "$app/"* ]]; then
    echo "Choose a regular output path outside $app" >&2
    exit 1
fi
if ! command -v "$builder" >/dev/null; then
    echo "Install dmgbuild==1.6.7 or provide its executable as the third argument." >&2
    exit 1
fi

/usr/bin/codesign --verify --deep --strict "$app"
python3 -I -B "$scripts/verify-engine.py" --reminders-only "$app/Contents/Helpers"
mkdir -p "$(dirname "$output")"
volume="消息桥"
if [[ "$(basename "$app")" == "消息桥试用版.app" ]]; then volume="消息桥试用版"; fi
# Publish only a verified image, including on repeat builds.
stage=$(mktemp -d "$(dirname "$output")/.dmg.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
"$builder" -s "$scripts/dmg-settings.py" -D "app=$app" -D "art=$art" "$volume" "$stage/new.dmg"
/usr/bin/hdiutil verify -quiet "$stage/new.dmg"
mv -f "$stage/new.dmg" "$output"
printf 'Verified %s\n' "$output"
