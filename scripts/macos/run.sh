#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$(pwd -P)
scripts="$root/scripts/macos"
base="$root/build/macos"
out="$root/dist/macos"
app="$out/消息桥.app"
fail() { printf '%s\n' "$*" >&2; exit 1; }
[[ "$(uname -s)" == Darwin ]] || fail "Mac 构建需要 macOS。其他系统请阅读 prompts/。"
# Finder may provide only the system PATH. Locate a Python with pip without
# sourcing private shell profiles or relying on a hard-coded user directory.
for py in "$(command -v python3 || true)" /opt/homebrew/bin/python3 /usr/local/bin/python3 \
          /Library/Frameworks/Python.framework/Versions/{Current,3.*}/bin/python3; do
    if [[ -x "$py" ]] && "$py" -I -B -c 'import pip,sys; sys.exit(sys.version_info < (3,10))' 2>/dev/null; then
        export PATH="$(dirname "$py"):$PATH"
        break
    fi
    py=""
done
[[ -n "$py" ]] || fail "需要带 pip 的 Python 3.10 或更高版本，详见 docs/BUILD.md。"
version=$(cat VERSION)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "VERSION 需要三段数字。"
for p in "$root/build" "$base" "$root/dist" "$out"; do
    [[ ! -L "$p" ]] || fail "构建目录不能是符号链接：$p"
done
case "${1:-}" in
    doctor)
        [[ "$(uname -m)" == arm64 ]] || fail "双架构构建请使用 Apple Silicon Mac 原生终端。"
        [[ "$(/usr/bin/arch -x86_64 /usr/bin/uname -m 2>/dev/null || true)" == x86_64 ]] \
            || fail "请先安装 Rosetta，详见 docs/BUILD.md。"
        for name in swiftc lipo otool; do xcrun --sdk macosx --find "$name" >/dev/null; done
        for name in codesign hdiutil curl ditto plutil file; do command -v "$name" >/dev/null || fail "缺少 $name"; done
        grep -qF "app_version=\"$version\"" engine/bridge.py || fail "VERSION 与引擎版本不一致。"
        while IFS= read -r dep; do
            [[ -z "$dep" || "$dep" == \#* ]] && continue
            grep -qxF "$dep" "$scripts/requirements-engine.txt" || fail "Mac 与共用依赖版本不一致：$dep"
        done < engine/requirements.txt
        echo "macOS $(sw_vers -productVersion) · arm64 + Rosetta · SDK $(xcrun --sdk macosx --show-sdk-version)"
        xcrun --sdk macosx swiftc --version
        python3 -I --version
        ;;
    setup) bash "$scripts/setup.sh" ;;
    test) bash "$scripts/test.sh" ;;
    build)
        bash "$scripts/build-engine.sh"
        bash "$scripts/build-app.sh" "$base/runtime" "$app" "$base/swift"
        [[ ! -e "$app/Contents/Resources/Application.json" ]] || fail "本机版不应包含应用凭据。"
        for cpu in arm64 x86_64; do
            /usr/bin/arch "-$cpu" "$app/Contents/MacOS/MessageBridge" --check-engine
        done
        ;;
    dmg) bash "$scripts/build-dmg.sh" "$app" "$out/消息桥-$version.dmg" "$base/dmg/bin/dmgbuild" ;;
    guide) python3 -I -B "$scripts/render-guide.py" ;;
    trial) python3 -I -B "$scripts/package-trial.py" ;;
    clean)
        [[ -f "$root/clients/macos/Sources/main.swift" && -f "$root/Makefile" ]] || fail "请确认仓库位置。"
        if [[ -d "$base" ]]; then rm -rf -- "$base"; fi
        echo "已清理 build/macos，保留 dist。"
        ;;
    *) fail "请在仓库根目录运行 make help。" ;;
esac
