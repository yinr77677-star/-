"""Verify a packaged engine without access to real sessions, credentials or user settings."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile

# Earlier workers included names or chat types. Both architectures must
# exercise the fixed bell/star templates before packaging.
REQUIRED_REMINDER_POLICY = 3


def check_reminders(executable, arch):
    """Check the actual packaged worker, not just the app version or filename."""
    with tempfile.TemporaryDirectory(prefix="MessageBridge privacy ") as home:
        env = {"HOME": home, "TMPDIR": home, "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"}
        try:
            result = subprocess.run(
                ["/usr/bin/arch", f"-{arch}", executable, "--check-reminder-privacy"],
                cwd=home, env=env, input=b"", capture_output=True, timeout=60, check=True,
            )
            report = json.loads(result.stdout)
            if (isinstance(report, dict) and set(report) == {"event", "ok", "policy"}
                    and report["event"] == "reminder_privacy" and report["ok"] is True
                    and type(report["policy"]) is int and report["policy"] == REQUIRED_REMINDER_POLICY):
                return
        except (OSError, ValueError, subprocess.SubprocessError):
            pass
    raise SystemExit(f"{arch} 引擎未通过匿名提醒与特别关注自检。请先重新构建新版引擎。")


def inspect(root, arch):
    executable = root / "bridge"
    paths = list(root.rglob("*"))
    for path in paths:
        if (not path.resolve().is_relative_to(root) or path.name.startswith(".env")
                or ".session" in path.name or path.name in {"sessions", "venv", ".venv"}):
            raise SystemExit(f"Unexpected runtime content: {path.name}")
    binaries = [executable] + [p for p in paths if p.suffix in (".so", ".dylib")]
    cpu = subprocess.check_output(["/usr/bin/lipo", "-archs", executable], text=True).strip()
    if cpu != arch:
        raise SystemExit(f"Expected {arch}, got {cpu}")
    check_reminders(executable, arch)
    libraries = subprocess.check_output(["/usr/bin/otool", "-L", *binaries], text=True)
    for line in libraries.splitlines():
        if line.startswith("\t") and not line.strip().startswith(
                ("/usr/lib/", "/System/Library/", "@rpath/", "@loader_path/", "@executable_path/")):
            raise SystemExit(f"Unexpected dynamic dependency: {line.strip()}")
    with tempfile.TemporaryDirectory(prefix="MessageBridge 测试 ") as home:
        env = {"HOME": home, "PATH": "/usr/bin:/bin", "TMPDIR": home, "LANG": "en_US.UTF-8"}
        cmd = ["/usr/bin/arch", f"-{arch}", executable]
        result = subprocess.run(cmd + ["--self-test"], cwd=home, env=env, check=True,
                                capture_output=True, timeout=150)
        if json.loads(result.stdout) != {"event": "selftest", "ok": True}:
            raise SystemExit("Unexpected worker self-test event")
        # Keep stdin open while checking the native pipe protocol. Immediate
        # EOF is interpreted by the child as the owning app exiting.
        with subprocess.Popen(cmd, cwd=home, env=env, stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE) as child:
            try:
                child.stdin.write(b'{"cmd":"logout","expected_user_id":0}\n')
                child.stdin.flush()
                rc = child.wait(timeout=40)
                result = json.loads(child.stdout.read())
                if (rc or result.get("event") != "error" or result.get("code") != "config"
                        or result.get("message") != "保存的 Telegram 账号信息无效。"):
                    raise SystemExit("Unexpected response to invalid offline probe")
            finally:
                if child.poll() is None:
                    child.kill()
    print(f"{arch}: linked libraries, self-test and offline pipe protocol OK")


if __name__ == "__main__":
    if sys.argv[1:2] == ["--reminders-only"]:
        base = Path(sys.argv[2]).resolve()
        for abi in ("arm64", "x86_64"):
            check_reminders(base / abi / "bridge", abi)
        print(f"Both engines passed anonymous reminder checks (policy {REQUIRED_REMINDER_POLICY}).")
    else:
        inspect(Path(sys.argv[1]).resolve(), sys.argv[2])
