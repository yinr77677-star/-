"""Native build entry point. Run on the OS for which the package is intended."""

import argparse
import os
import platform
import shutil
import subprocess
import sys
import venv
from pathlib import Path

# Also support isolated invocation with python -I.
sys.path.insert(0, str(Path(__file__).resolve().parent))
from compile_app import CONFIG, PREVIEW, ROOT, TARGET, compile_flutter, publisher_keys

CLIENT = ROOT / "clients/flutter"


def run(*args, directory=ROOT, env=None):
    subprocess.run(args, cwd=directory, env=env, check=True)


def interpreter():
    if TARGET == "macos":
        run("make", "setup")
        return ROOT / "build/macos/engine-build/build-arm64/bin/python"
    if sys.version_info[:2] != (3, 13) or platform.machine().lower() not in (
        "amd64",
        "x86_64",
    ):
        raise SystemExit("Use native Python 3.13 x64 for Windows/Linux.")
    env = ROOT / "build/flutter" / TARGET / "venv"
    python = env / ("Scripts/python.exe" if TARGET == "windows" else "bin/python")
    if not python.is_file():
        venv.create(env, with_pip=True)
    run(python, "-I", "-m", "pip", "install", "-r", "scripts/flutter/requirements.txt")
    run(python, "-I", "-m", "pip", "check")
    return python


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "mode", choices=["test", "run", "build", "preview"], nargs="?", default="build"
    )
    parser.add_argument(
        "--target", choices=["macos", "linux", "windows"], default=TARGET
    )
    args = parser.parse_args()
    if not TARGET or args.target != TARGET:
        raise SystemExit("Use a native host for the requested platform.")
    os.environ.pop(PREVIEW, None)
    if args.mode == "preview":
        os.environ[PREVIEW] = "1"
    if args.mode != "test":
        publisher_keys(os.environ)
    flutter = shutil.which("flutter")
    if not flutter and os.getenv("FLUTTER_ROOT"):
        location = Path(os.environ["FLUTTER_ROOT"]) / "bin"
        os.environ["PATH"] = str(location) + os.pathsep + os.environ.get("PATH", "")
        flutter = shutil.which("flutter")
    if not flutter:
        raise SystemExit("Flutter is missing from PATH. See docs/FLUTTER.md.")
    if TARGET == "macos" and args.mode != "test":
        run("xcodebuild", "-version")
    if (
        TARGET == "windows"
        and args.mode in ("build", "preview")
        and not shutil.which("pwsh")
    ):
        raise SystemExit("PowerShell 7 is required.")
    run(sys.executable, "-X", "utf8", "-I", "-B", "scripts/check-repo.py")
    config = os.environ.pop(CONFIG, None)
    python = interpreter()
    run(flutter, "pub", "get", "--enforce-lockfile", directory=CLIENT)
    if args.mode == "run":
        if config:
            os.environ[CONFIG] = config
        compile_flutter(TARGET, debug=True, python=python)
        return
    run(python, "-I", "-B", "scripts/flutter/test_compile_app.py")
    run(python, "-I", "-B", "scripts/test-engine.py")
    run(flutter, "analyze", "--no-pub", directory=CLIENT)
    env = dict(os.environ, MB_TEST_PYTHON=str(python))
    run(
        flutter, "test", "--no-pub", "--reporter", "expanded", directory=CLIENT, env=env
    )
    if args.mode == "test":
        return
    env = dict(os.environ)
    if config:
        env[CONFIG] = config
    if TARGET != "macos":
        env["PATH"] = str(python.parent) + os.pathsep + env["PATH"]
    if TARGET == "windows":
        run("pwsh", "-NoProfile", "-File", "scripts/flutter/windows.ps1", env=env)
    else:
        run("bash", f"scripts/flutter/{TARGET}.sh", env=env)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.exit(error.returncode)
