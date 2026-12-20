"""Stage and verify a native Windows or Linux worker, without reading live data."""

import importlib.metadata
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from inject import ROOT, inject


def verify(exe: Path):
    def check(args, expected, line=None):
        raw = subprocess.check_output([exe, *args], input=line, timeout=45)
        if json.loads(raw) != expected:
            raise SystemExit("Packaged worker failed its offline verification")

    check(["--self-test"], {"event": "selftest", "ok": True})
    check(
        ["--check-reminder-privacy"],
        {"event": "reminder_privacy", "policy": 3, "ok": True},
    )
    check(
        ["--controller"], {"ok": False, "reason": "unavailable"}, b'{"op":"invalid"}\n'
    )
    with subprocess.Popen(
        [exe], stdin=subprocess.PIPE, stdout=subprocess.PIPE
    ) as child:
        try:
            child.stdin.write(b'{"cmd":"logout","expected_user_id":0}\n')
            child.stdin.flush()
            code = child.wait(timeout=35)
            event = json.loads(child.stdout.read())
            if code or event.get("event") != "error" or event.get("code") != "config":
                raise SystemExit("Expected offline rejection of invalid profile")
        finally:
            if child.poll() is None:
                child.kill()
    print("Worker and anonymous IPC checks passed.")


def notices(destination):
    with (destination / "ENGINE-NOTICES.txt").open("w", encoding="utf-8") as file:
        for name in (
            "Python",
            "aiohttp",
            "telethon",
            "python-socks",
            "certifi",
            "pyinstaller",
            "pyaes",
            "rsa",
            "pyasn1",
            "idna",
            "multidict",
            "attrs",
            "yarl",
            "propcache",
            "frozenlist",
            "aiosignal",
            "aiohappyeyeballs",
        ):
            if name == "Python":
                file.write(
                    f"Python {sys.version}\nhttps://docs.python.org/3/license.html\n"
                )
                license_path = next(
                    (
                        p
                        for p in (
                            Path(sys.base_prefix) / "LICENSE.txt",
                            Path(os.__file__).parent / "LICENSE.txt",
                        )
                        if p.is_file()
                    ),
                    None,
                )
                if license_path:
                    file.write(license_path.read_text(encoding="utf-8"))
                continue
            dist = importlib.metadata.distribution(name)
            file.write(
                f"\n\n{name} {dist.version}\nhttps://pypi.org/project/{name}/{dist.version}/\n"
            )
            for item in dist.files or ():
                if item.parts[0].endswith(
                    ".dist-info"
                ) and item.name.upper().startswith(
                    ("LICENSE", "LICENCE", "COPYING", "NOTICE")
                ):
                    file.write(dist.locate_file(item).read_text(encoding="utf-8"))


def build(target: Path):
    if sys.platform not in ("win32", "linux") or target.name != "MessageBridge":
        raise SystemExit(
            "Use a dedicated Windows/Linux staging directory named MessageBridge"
        )
    if target.exists() or target.is_symlink():
        raise SystemExit("Refusing to reuse a previously populated release directory")
    target.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="mb-") as tmp:
        work = Path(tmp)
        for module in ("bridge.py", "proxy_control.py"):
            shutil.copyfile(ROOT / "engine" / module, work / module)
        env = {
            key: value
            for key, value in os.environ.items()
            if key != "MESSAGEBRIDGE_CONFIG"
        }
        subprocess.run(
            [
                sys.executable,
                "-I",
                "-B",
                "-m",
                "PyInstaller",
                "--clean",
                "--noconfirm",
                "--onedir",
                "--console",
                "--noupx",
                "--log-level",
                "WARN",
                "--name",
                "bridge",
                "--collect-data",
                "certifi",
                "--exclude-module",
                "tkinter",
                "--exclude-module",
                "pytest",
                "bridge.py",
            ],
            cwd=work,
            check=True,
            env=env,
        )
        shutil.copytree(work / "dist/bridge", target / "engine", symlinks=True)
    for p in target.rglob("*"):
        if (
            not p.resolve().is_relative_to(target.resolve())
            or ".session" in p.name
            or p.name.startswith(".env")
        ):
            raise SystemExit("Unexpected file in worker output")
    notices(target)
    verify(target / "engine" / ("bridge.exe" if os.name == "nt" else "bridge"))
    inject(target)


if __name__ == "__main__":
    build(Path(sys.argv[1]).absolute())
