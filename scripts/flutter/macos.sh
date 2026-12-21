#!/bin/bash
# Build both packaged workers and the universal Flutter runner on Apple Silicon.
# Only explicit previews can omit application credentials. No existing installed application is touched.
set -euo pipefail
umask 022
cd "$(dirname "$0")/../.."
root=$(pwd -P)
client="$root/clients/flutter"
runtime="$root/build/macos/runtime"
out="$root/dist/flutter/macos"
version=$(cat VERSION)
suffix=""
if [[ "${MB_PREVIEW_ONLY:-}" == 1 ]]; then suffix="-preview"; fi
fail() { printf '%s\n' "$*" >&2; exit 1; }

[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "VERSION 应为三段数字。"
[[ "$(uname -s)" == Darwin ]] || fail "请在 Apple Silicon Mac 上打包。"
xcodebuild -version >/dev/null || fail "需要完整 Xcode 和已配置的开发者目录。"
command -v flutter >/dev/null || fail "找不到 Flutter SDK。"
for dir in "$root/dist" "$root/dist/flutter" "$out"; do
    [[ ! -L "$dir" ]] || fail "拒绝写入符号链接目录 $dir"
done
app="$out/消息桥$suffix.app"
image="$out/消息桥-$version-macOS$suffix.dmg"
[[ ! -L "$app" && ! -L "$image" && ! -d "$image" ]] || fail "请核对输出位置。"

make setup
bash scripts/macos/build-engine.sh
(
    cd "$client"
    # Keep this setting local to the invocation. Release normally builds both
    # architectures. Reject a thin output even if Xcode overrides the options.
    FLUTTER_MACOS_ARM64_ONLY=false FLUTTER_XCODE_ARCHS="arm64 x86_64" \
    FLUTTER_XCODE_ONLY_ACTIVE_ARCH=NO python3 -I -B "$root/scripts/flutter/compile_app.py" build macos
)

sourceApp="$client/build/macos/Build/Products/Release/message_bridge.app"
[[ -d "$sourceApp" && ! -L "$sourceApp" ]] || fail "未找到 Flutter Release 产物。"
mkdir -p "$out"
stage=$(mktemp -d "$out/.package.XXXXXXXX")
cleanup() {
    if [[ -d "$stage/previous.app" && ! -e "$app" ]]; then
        mv "$stage/previous.app" "$app" || return 1
    fi
    rm -rf -- "$stage"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
bundle="$stage/消息桥$suffix.app"
contents="$bundle/Contents"
resources="$contents/Resources/MessageBridge"
engine="$resources/engine"
/usr/bin/ditto --norsrc --noextattr --noacl "$sourceApp" "$bundle"
plist="$contents/Info.plist"
identifier=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")
[[ -n "$identifier" && "$identifier" != app.messagebridge.mac ]] || fail "Flutter 必须使用独立的应用标识。"
if [[ -e "$app" ]]; then
    previous=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")
    [[ "$identifier" == "$previous" ]] || fail "输出目录含其他应用，请先移走。"
fi
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")" == "$version" ]] \
    || fail "Flutter 应用版本与 VERSION 不一致。"
executable=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$plist")
/usr/bin/lipo "$contents/MacOS/$executable" -verify_arch arm64 x86_64
for framework in App FlutterMacOS; do
    /usr/bin/lipo "$contents/Frameworks/$framework.framework/$framework" -verify_arch arm64 x86_64
done

# Preserve the runner's framework layout and Xcode's nested signatures.
# Store only dedicated PyInstaller trees inside the reserved resource path.
[[ ! -e "$resources" && ! -L "$resources" ]] || fail "Flutter 模板不应预置引擎或凭据。"
mkdir -p "$engine"
/usr/bin/install -m 644 "$runtime/ENGINE-NOTICES.txt" "$resources/ENGINE-NOTICES.txt"
for cpu in arm64 x86_64; do
    /usr/bin/ditto --norsrc --noextattr --noacl "$runtime/$cpu" "$engine/$cpu"
done
[[ ! -e "$resources/Application.json" ]] || fail "禁止携带独立凭据文件。"
find "$engine" -type f -print0 | while IFS= read -r -d '' path; do
    if [[ "$(/usr/bin/file -b "$path")" == Mach-O* ]]; then
        if ! /usr/bin/codesign --verify --strict "$path" 2>/dev/null; then
            /usr/bin/codesign --force --timestamp=none --sign - "$path"
        fi
        /usr/bin/codesign --verify --strict "$path"
    fi
done
# Ensure plugins and native dependencies work on Intel as well as Apple Silicon.
find "$contents/Frameworks" -type f -print0 | while IFS= read -r -d '' path; do
    if [[ "$(/usr/bin/file -b "$path")" == Mach-O* ]]; then
        /usr/bin/lipo "$path" -verify_arch arm64 x86_64
    fi
done
/usr/bin/codesign --force --timestamp=none --sign - "$bundle"
/usr/bin/codesign --verify --deep --strict "$bundle"

# Probe the actual staged binaries, with a deliberately invalid controller
# command that is rejected before opening any configuration file or socket.
for cpu in arm64 x86_64; do
    python3 -I -B scripts/flutter/compile_app.py verify "$contents/MacOS/$executable" --arch "$cpu"
    python3 -I -B scripts/macos/verify-engine.py "$engine/$cpu" "$cpu"
    result=$(printf '%s\n' '{"op":"invalid"}' | /usr/bin/arch "-$cpu" "$engine/$cpu/bridge" --controller)
    [[ "$result" == '{"ok":false,"reason":"unavailable"}' ]] || fail "控制器离线自检失败。"
done

"$root/build/macos/dmg/bin/dmgbuild" -s "$root/scripts/macos/dmg-settings.py" \
    -D "app=$bundle" -D "art=$root/clients/macos/Art" "消息桥" "$stage/new.dmg"
/usr/bin/hdiutil verify -quiet "$stage/new.dmg"
if [[ -e "$app" ]]; then mv "$app" "$stage/previous.app"; fi
mv "$bundle" "$app"
mv -f "$stage/new.dmg" "$image"
printf '已验证 Flutter macOS 本地签名构建\n%s\n%s\n' "$app" "$image"
