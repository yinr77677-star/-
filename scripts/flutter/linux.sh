#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ "$(uname -s)-$(uname -m)" == Linux-x86_64 ]] || { echo 'Linux x86_64 required'; exit 1; }
version=$(cat VERSION)
suffix=""
if [[ "${MB_PREVIEW_ONLY:-}" == 1 ]]; then suffix="-preview"; fi
mkdir -p dist/flutter/linux
stage=$(mktemp -d "$PWD/dist/flutter/linux/.stage.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
python3 -I -B scripts/flutter/compile_app.py build linux
root="$stage/pkg"
app="$root/opt/messagebridge"
mkdir -p "$app" "$root"/{DEBIAN,usr/share/applications,usr/share/icons/hicolor/256x256/apps}
cp -a clients/flutter/build/linux/x64/release/bundle/. "$app/"
python3 -I -B scripts/flutter/package_engine.py "$app/MessageBridge"
test -x "$app/message_bridge"
test ! -e "$app/MessageBridge/Application.json"
python3 -I -B scripts/flutter/compile_app.py verify "$app/message_bridge"
install -m644 clients/flutter/assets/icon.png "$root/usr/share/icons/hicolor/256x256/apps/app.messagebridge.desktop.png"
cat > "$root/usr/share/applications/app.messagebridge.desktop.desktop" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=消息桥
Comment=仅发送固定的消息提醒
Exec=/opt/messagebridge/message_bridge
Icon=app.messagebridge.desktop
Terminal=false
Categories=Network;InstantMessaging;
StartupWMClass=message_bridge
DESKTOP
cat > "$root/DEBIAN/control" <<CONTROL
Package: messagebridge-desktop
Version: $version
Architecture: amd64
Maintainer: MessageBridge Maintainers <maintainers@messagebridge.invalid>
Section: net
Priority: optional
Depends: libgtk-3-0t64 | libgtk-3-0, libsecret-1-0, libnotify4, libayatana-appindicator3-1, libjsoncpp25, libstdc++6, libc6 (>= 2.39), libglib2.0-0t64 | libglib2.0-0
Recommends: gnome-keyring | default-dbus-session-bus, xdg-desktop-portal, fonts-noto-cjk
Description: MessageBridge privacy notifications for Linux desktop
 Sends fixed text notifications through the user's own webhook.
CONTROL
if ldd "$app/message_bridge" | grep -q 'not found'; then echo "Missing shared library"; exit 1; fi
if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
  timeout 90s xvfb-run -a dbus-run-session -- "$app/message_bridge" --check-engine
fi
deb="dist/flutter/linux/消息桥-$version-linux-amd64$suffix.deb"
dpkg-deb --root-owner-group --build "$root" "$stage/package.deb"
dpkg-deb --info "$stage/package.deb"
mv "$stage/package.deb" "$deb"
printf 'Built %s\n' "$deb"
