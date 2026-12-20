#!/bin/bash
# Build with macOS Command Line Tools from an already staged dual-architecture engine.
# Usage: bash scripts/macos/build-app.sh RUNTIME_DIR OUT_APP [WORK_DIR [APPLICATION_JSON]]
set -euo pipefail
umask 022
fail() { printf '%s\n' "$*" >&2; exit 1; }
if [[ $# -lt 2 || $# -gt 4 || $2 != *.app ]]; then
    fail "Usage: $0 RUNTIME_DIR OUT_APP [WORK_DIR [APPLICATION_JSON]]"
fi
project=$(cd "$(dirname "$0")/../.." && pwd -P)
runtime=$(cd "$1" && pwd -P)
work=${3:-"${TMPDIR:-/tmp}/MessageBridge-build"}
mkdir -p "$work" "$(dirname "$2")"
work=$(cd "$work" && pwd -P)
parent=$(cd "$(dirname "$2")" && pwd -P)
out="$parent/$(basename "$2")"
identifier=app.messagebridge.mac
architectures=(arm64 x86_64)

# Build in isolation. A failed rebuild must leave the installed copy intact.
[[ ! -L "$out" ]] || fail "Refusing to replace a symbolic link: $out"
if [[ -e "$out" ]]; then
    previous_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$out/Contents/Info.plist" 2>/dev/null || true)
    [[ "$previous_id" == "$identifier" ]] || fail "Unrelated output already exists: $out"
fi
for cpu in "${architectures[@]}"; do
    helper="$runtime/$cpu"
    [[ -x "$helper/bridge" && -d "$helper/_internal" ]] || fail "Missing engine for $cpu"
    /usr/bin/lipo "$helper/bridge" -verify_arch "$cpu"
done
[[ -f "$runtime/ENGINE-NOTICES.txt" ]] || fail "Missing ENGINE-NOTICES.txt"
python3 -I -B "$project/scripts/macos/verify-engine.py" --reminders-only "$runtime"
[[ -f "$project/clients/macos/Sources/main.swift" ]] || fail "Missing Sources/main.swift"
if [[ $# -eq 4 && ! -f "$4" ]]; then
    fail "Missing application configuration: $4"
fi

stage=$(mktemp -d "$parent/.messagebridge.XXXXXXXX")
cleanup() {
    if [[ -e "$stage/previous" && ! -e "$out" ]]; then
        mv "$stage/previous" "$out" || return 1
    fi
    rm -rf "$stage"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
bundle="$stage/消息桥.app"
contents="$bundle/Contents"
mkdir -p "$contents"/{MacOS,Helpers,Resources} "$work/ModuleCache"
module_cache=$(cd "$work/ModuleCache" && pwd -P)

cat > "$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
    <key>CFBundleName</key><string>消息桥</string>
    <key>CFBundleDisplayName</key><string>消息桥</string>
    <key>CFBundleIdentifier</key><string>app.messagebridge.mac</string>
    <key>CFBundleExecutable</key><string>MessageBridge</string>
    <key>CFBundleIconFile</key><string>AppIcon.icns</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>VERSION</string>
    <key>CFBundleVersion</key><string>10</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
/usr/bin/plutil -replace CFBundleShortVersionString -string "$(cat "$project/VERSION")" "$contents/Info.plist"
/usr/bin/plutil -lint "$contents/Info.plist" >/dev/null
/usr/bin/install -m 644 "$project/clients/macos/Art/AppIcon.icns" "$contents/Resources/AppIcon.icns"
/usr/bin/install -m 644 "$runtime/ENGINE-NOTICES.txt" "$contents/Resources/ENGINE-NOTICES.txt"
# Never discover a configuration from the source tree or from a prior bundle.
if [[ $# -eq 4 ]]; then
    python3 -I - "$4" "$contents/Resources/Application.json" <<'PY'
import json, re, sys
with open(sys.argv[1], encoding="utf-8") as stream:
    data = json.load(stream)
if (type(data) is not dict or set(data) != {"api_id", "api_hash"}
        or type(data["api_id"]) is not int or not 0 < data["api_id"] < 2**31
        or type(data["api_hash"]) is not str or not re.fullmatch("[a-fA-F0-9]{32}", data["api_hash"])):
    raise SystemExit("Expected exactly api_id (integer) and api_hash (32 hex characters).")
with open(sys.argv[2], "x", encoding="utf-8") as stream:
    json.dump(data, stream)
PY
fi

sdk=$(xcrun --sdk macosx --show-sdk-path)
for cpu in "${architectures[@]}"; do
    printf 'Compiling MessageBridge for %s\n' "$cpu"
    xcrun --sdk macosx swiftc -sdk "$sdk" -target "$cpu-apple-macosx13.0" \
        -module-name MessageBridge -module-cache-path "$module_cache" \
        -O -whole-module-optimization "$project"/clients/macos/Sources/*.swift -o "$stage/$cpu"
    /usr/bin/ditto --norsrc --noextattr --noacl "$runtime/$cpu" "$contents/Helpers/$cpu"
    # Apple reserves Helpers for code. Keep the engine's mixed data/library
    # tree intact under Resources and expose its expected relative location.
    mkdir -p "$contents/Resources/Engine/$cpu"
    mv "$contents/Helpers/$cpu/_internal" "$contents/Resources/Engine/$cpu/_internal"
    ln -s "../../Resources/Engine/$cpu/_internal" "$contents/Helpers/$cpu/_internal"
done
executable="$contents/MacOS/MessageBridge"
/usr/bin/lipo -create "$stage/arm64" "$stage/x86_64" -output "$executable"
/usr/bin/lipo "$executable" -verify_arch arm64 x86_64

# Sign actual Mach-O files only. Leave correctly signed PyInstaller modules and links intact.
find "$contents/Helpers" "$contents/Resources/Engine" -type f -print0 | while IFS= read -r -d '' path; do
    if [[ "$(/usr/bin/file -b "$path")" == Mach-O* ]]; then
        if ! /usr/bin/codesign --verify --strict "$path" 2>/dev/null; then
            /usr/bin/codesign --force --timestamp=none --sign - "$path"
            /usr/bin/codesign --verify --strict "$path"
        fi
    fi
done
/usr/bin/codesign --force --timestamp=none --sign - "$bundle"
/usr/bin/codesign --verify --deep --strict "$bundle"

if [[ -e "$out" ]]; then
    mv "$out" "$stage/previous"
fi
mv "$bundle" "$out"
printf 'Verified universal app: %s\n' "$out"
