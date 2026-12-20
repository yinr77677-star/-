"""Finder layout for MessageBridge, executed by dmgbuild 1.6.7."""

import os
import plistlib
from pathlib import Path

app = Path(defines["app"])
art = Path(defines["art"])

format = "UDZO"
filesystem = "HFS+"
files = [str(app)]
symlinks = {"Applications": "/Applications"}
icon = str(art / "AppIcon.icns")
background = str(art / "Installer.png")

window_rect = ((160, 120), (640, 380))
default_view = "icon-view"
show_toolbar = show_sidebar = show_status_bar = show_pathbar = False
arrange_by = None
icon_size = 112
text_size = 13
icon_locations = {app.name: (166, 215), "Applications": (474, 215)}


def create_hook(mount_point, options):
    # dmgbuild uses ditto. Check the installed bundle before compressing the volume.
    contents = Path(mount_point) / app.name / "Contents"
    with (contents / "Info.plist").open("rb") as info:
        executable = contents / "MacOS" / plistlib.load(info)["CFBundleExecutable"]
    if not executable.is_file() or not os.access(executable, os.X_OK):
        raise RuntimeError(f"Missing app executable on the disk image: {executable}")
