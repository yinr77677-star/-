"""离线检查待分享源码。仅报告相对路径与类别，不回显匹配文本。"""
import argparse
import fnmatch
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
# 与 ZIP 模式共用。Git 环境下即使使用 git add -f 也会检查。
GENERATED = set("""
build dist out target bin obj venv .dart_tool .pub-cache ephemeral pods .plugin_symlinks .symlinks __pycache__ .pytest_cache .mypy_cache
.ruff_cache .build deriveddata xcuserdata .vs .vscode .idea
""".split())
BLOCKED = """
.env .env.* application.json *.local.json *.local.yml *.local.yaml proxy.yaml proxy.yml proxies.yaml proxies.yml
*credentials*.json *secrets*.json *.session* *.sqlite* *.db *.log *.pem
*.key *.p12 *.pfx *.mobileprovision *.provisionprofile config.yaml config.yml
clash.yaml mihomo.yaml *.py[cod] *.exe *.dll *.pyd *.so *.dylib *.o *.a
*.msi *.deb *.appimage *.rpm *.dmg *.pkg *.zip *.tar *.tar.* *.tgz *.7z *.bundle
id_rsa id_ed25519 *.env *.ovpn *.ppk *.kdbx *.keychain* .ds_store ._* thumbs.db desktop.ini .coverage *.xcuserstate
""".split()
RULES = {
    "应用凭据": r"""(?:\b(?:tg|telegram|mb)[_-]?)?api[_-]?(?:id|hash)["']?\s*[:=]\s*["']?(?:[1-9]\d{1,}|[a-f0-9]{32})\b""",
    "机器人地址": r"""webhook/send\?key=(?!(?:example_local|testing-only)(?![\w-]))[\w%-]{5,}""",
    "登录令牌": r"""tg://login\?token=(?!placeholder\b)[\w%-]{5,}|\b\d{6,12}:[\w-]{30,}""",
    "会话凭据": r"""(?:session|string_session|auth_key|access_token|password)["']?\s*[:=]\s*["'](?!mock-session["'])[\w/+_.=-]{12,}|\b1[A-Za-z0-9_-]{345,}={0,2}""",
    "私钥": r"-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----",
    "代理或订阅": r"""(?:ssr?|vmess|vless|trojan|hysteria2?)://[\w%-]{10,}|(?:https?|socks5h?)://[^/\s@"']+:[^/\s@"']+@|https?://[^\s"']+/subscribe\?token=[\w%-]{5,}""",
}
PATTERNS = [(label, re.compile(pattern, re.I)) for label, pattern in RULES.items()]


def generated(name):
    return (name.lower() in GENERATED or name.lower().startswith(".venv")
            or name.lower().endswith((".app", ".dsym", ".egg-info")))


def check(path, read):
    if (any(generated(p) or p.lower() in {"secrets", "private", "logs"} for p in path.parts[:-1])
            or (path.name != ".env.example" and any(
                fnmatch.fnmatchcase(path.name.lower(), mask) for mask in BLOCKED))):
        return "本机资料或构建文件"
    data = read()
    if path.suffix == ".ico" and data.startswith(b"\x00\x00\x01\x00"):
        return
    if data.startswith(b"icns") and path.suffix == ".icns":
        return
    if data.startswith(b"\x89PNG\r\n\x1a\n") and path.suffix == ".png":
        return
    try:
        text = data.decode("utf-8")
    except UnicodeError:
        return "非 UTF-8 或未批准的二进制文件"
    if "\0" in text:
        return "含空字节的文件"
    for label, pattern in PATTERNS:
        if pattern.search(text):
            return label


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, stderr=subprocess.DEVNULL)


def scan(staged):
    if staged:
        if not (ROOT / ".git").exists():
            raise ValueError
        for row in git("ls-files", "--stage", "-z").split(b"\0"):
            if row:
                meta, name = row.split(b"\t", 1)
                mode, oid, stage = meta.split()
                path = Path(os.fsdecode(name))
                if mode not in (b"100644", b"100755") or stage != b"0":
                    yield path, "链接、子模块或未解决冲突"
                else:
                    yield path, check(path, lambda: git("cat-file", "blob", oid.decode()))
        return
    if (ROOT / ".git").exists():
        files = git("ls-files", "--cached", "--others", "--exclude-standard", "-z")
        paths = (Path(os.fsdecode(p)) for p in files.split(b"\0") if p)
    else:
        def fail(err):
            raise err
        paths = []
        for folder, dirs, names in os.walk(ROOT, onerror=fail):
            dirs[:] = [d for d in dirs if not generated(d) and d != ".git"]
            base = Path(folder).relative_to(ROOT)
            paths.extend(base / name for name in names)
            paths.extend(base / d for d in dirs if (ROOT / base / d).is_symlink())
    for path in paths:
        p = ROOT / path
        if any((ROOT / d).is_symlink() for d in reversed(path.parents)) or p.is_symlink():
            yield path, "符号链接"
        elif p.exists():
            yield path, check(path, p.read_bytes) if p.is_file() else "特殊文件"


def main():
    # -I ignores PYTHONUTF8. Windows redirected output can default to CP1252.
    if os.name == "nt":
        for output in (sys.stdout, sys.stderr):
            output.reconfigure(encoding="utf-8", errors="backslashreplace")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--staged", action="store_true", help="检查 Git 暂存区完整快照")
    args = parser.parse_args()
    total = errors = 0
    try:
        for path, reason in scan(args.staged):
            total += 1
            if reason:
                errors += 1
                print(f"{path.as_posix()!r}  {reason}", file=sys.stderr)
    except (OSError, ValueError, subprocess.CalledProcessError):
        print("检查未完成，请检查文件权限、Git 和仓库状态。", file=sys.stderr)
        return 2
    print(f"检查了 {total} 个文件，可疑项 {errors} 个。")
    return int(bool(errors) or not total)


if __name__ == "__main__":
    sys.exit(main())
