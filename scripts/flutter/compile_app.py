"""Common Flutter compiler entry point for all three desktop targets.

Only the compiler sees the publisher's inputs. Never pass raw credential
values on the command line or copy the input file into an application.
"""

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from contextlib import contextmanager
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CLIENT = ROOT / "clients/flutter"
TARGET = {"darwin": "macos", "linux": "linux", "win32": "windows"}.get(sys.platform)
CONFIG = "MESSAGEBRIDGE_CONFIG"
PREVIEW = "MB_PREVIEW_ONLY"


def _unique_fields(pairs):
    data = dict(pairs)
    if len(data) != len(pairs):
        raise ValueError("duplicate fields")
    return data


def publisher_keys(env):
    """Fail before compiling when a distributable would be unusable."""
    if env.get(PREVIEW) == "1":
        if env.get(CONFIG):
            raise SystemExit("Preview builds cannot use MESSAGEBRIDGE_CONFIG.")
        return None
    if env.get("CI") or env.get("GITHUB_ACTIONS"):
        raise SystemExit("Public CI can only compile credential-free previews.")
    path = Path(
        env.get(CONFIG) or Path.home() / ".config/messagebridge/Application.json"
    )
    try:
        if (
            not path.is_absolute()
            or path.is_symlink()
            or path.resolve().is_relative_to(ROOT)
            or not path.is_file()
            or path.stat().st_size > 1024
        ):
            raise ValueError
        keys = json.loads(
            path.read_text(encoding="utf-8-sig"), object_pairs_hook=_unique_fields
        )
        if (
            type(keys) is not dict
            or set(keys) != {"api_id", "api_hash"}
            or type(keys["api_id"]) is not int
            or not 0 < keys["api_id"] < 2**31
            or type(keys["api_hash"]) is not str
            or not re.fullmatch(r"[a-fA-F0-9]{32}", keys["api_hash"])
        ):
            raise ValueError
        return keys
    except (OSError, RuntimeError, ValueError):
        raise SystemExit(
            "缺少有效的发布者凭据。请在 ~/.config/messagebridge/Application.json "
            "填写 api_id 和 api_hash，或用 MESSAGEBRIDGE_CONFIG 指定仓库外的绝对路径。"
            "无凭据测试请使用 desktop.py preview。"
        ) from None


@contextmanager
def compiler_args(keys):
    if keys is None:
        yield []
        return
    # Take an immutable snapshot for this invocation. The original may have a
    # BOM, a different extension, or be replaced after validation.
    with tempfile.TemporaryDirectory(prefix="mb-build-") as tmp:
        path = Path(tmp) / "defines.json"
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as file:
            json.dump(keys, file, ensure_ascii=True)
        yield [f"--dart-define-from-file={path}"]


def compile_flutter(target, *, debug=False, python=None):
    if target != TARGET:
        raise SystemExit("Please compile on the target operating system.")
    keys = publisher_keys(os.environ)
    env = os.environ.copy()
    env.pop(CONFIG, None)
    env.pop(PREVIEW, None)
    flutter = shutil.which("flutter")
    if not flutter:
        raise SystemExit("Flutter SDK is not on PATH.")
    if debug:
        if (
            keys is None
            or not python
            or not python.is_absolute()
            or not python.is_file()
        ):
            raise SystemExit(
                "Debug requires application credentials and a Python interpreter."
            )
        env.update(MB_PYTHON=str(python), MB_SCRIPT=str(ROOT / "engine/bridge.py"))
        command = [flutter, "run", "-d", target, "--debug", "--no-pub"]
    else:
        version = (ROOT / "VERSION").read_text().strip()
        command = [
            flutter,
            "build",
            target,
            "--release",
            "--no-pub",
            f"--build-name={version}",
        ]
    with compiler_args(keys) as flags:
        subprocess.run([*command, *flags], cwd=CLIENT, env=env, check=True)


def verify_compiled(exe, arch=None):
    """Run the staged executable, not a separate Dart fixture or the source."""
    if not exe.is_absolute() or not exe.is_file():
        raise SystemExit("Expected an absolute path to the staged executable.")
    preview = os.environ.get(PREVIEW) == "1"
    prefix = []
    if arch:
        if TARGET != "macos":
            raise SystemExit("Architecture selection requires macOS.")
        prefix = ["/usr/bin/arch", f"-{arch}"]
    if TARGET == "linux" and (
        os.getenv("GITHUB_ACTIONS")
        or not (os.getenv("DISPLAY") or os.getenv("WAYLAND_DISPLAY"))
    ):
        prefix = ["xvfb-run", "-a", "dbus-run-session", "--"]
    env = os.environ.copy()
    env.pop(CONFIG, None)
    expected = 3 if preview else 0
    try:
        probe = subprocess.run(
            [*prefix, exe, "--check-credentials"],
            check=False,
            cwd=exe.parent,
            env=env,
            capture_output=True,
            timeout=90,
        )
    except (OSError, subprocess.TimeoutExpired):
        raise SystemExit("Unable to check compiled credentials on this host.") from None
    if probe.returncode != expected:
        raise SystemExit("客户端编译凭据状态与构建模式不一致，停止打包。")
    print(
        "Verified credential-free preview."
        if preview
        else "Verified compiled application credentials."
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    actions = parser.add_subparsers(dest="action", required=True)
    build = actions.add_parser("build")
    build.add_argument("platform", choices=["macos", "windows", "linux"])
    check = actions.add_parser("verify")
    check.add_argument("executable", type=Path)
    check.add_argument("--arch", choices=["arm64", "x86_64"])
    args = parser.parse_args()
    if args.action == "build":
        compile_flutter(args.platform)
    else:
        verify_compiled(args.executable, args.arch)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.exit(error.returncode)
