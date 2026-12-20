"""Publisher-only utility. Personal config and credentials are never autodetected."""
import getpass
import json
import plistlib
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
OUT = HERE.parent.parent
VERSION = "1.0.6"


def configure(template, target, app_id, app_hash):
    if (not re.fullmatch("[0-9]{1,10}", app_id) or not (0 < int(app_id) < 2**31)
            or not re.fullmatch("[a-fA-F0-9]{32}", app_hash)):
        raise SystemExit("应用凭据格式不正确。")
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", template], check=True)
    src = template / "Contents/Resources/Application.json"
    if src.exists() or target.exists():
        raise SystemExit("请使用未内置凭据的消息桥原始应用，并选择空的输出位置。")
    if any(p.is_symlink() and not p.resolve().is_relative_to(template.resolve()) for p in template.rglob("*")):
        raise SystemExit("应用含外部链接，已中止。")
    attrs = plistlib.loads((template / "Contents/Info.plist").read_bytes())
    if (attrs.get("CFBundleIdentifier") != "app.messagebridge.mac" or
            attrs.get("CFBundleShortVersionString") != VERSION):
        raise SystemExit(f"请使用消息桥 {VERSION} 本机隐私提醒版作为模板。")
    subprocess.run([sys.executable, "-I", "-B", HERE / "verify-engine.py", "--reminders-only",
                    template / "Contents/Helpers"], check=True)
    subprocess.run(["/usr/bin/ditto", "--norsrc", "--noextattr", "--noacl", template, target], check=True)
    info = target / "Contents/Info.plist"
    attrs.update(CFBundleIdentifier="app.messagebridge.mac.trial", CFBundleName="消息桥试用版",
                 CFBundleDisplayName="消息桥试用版", CFBundleVersion="11")
    info.write_bytes(plistlib.dumps(attrs))
    path = target / "Contents/Resources/Application.json"
    with path.open("x", encoding="utf8") as f:
        json.dump({"api_id": int(app_id), "api_hash": app_hash}, f)
    path.chmod(0o644)
    subprocess.run(["/usr/bin/codesign", "--force", "--timestamp=none", "--sign", "-", target], check=True)
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", "--deep", target], check=True)
    probe = subprocess.run([target/"Contents/MacOS/MessageBridge", "--check-trial"],
                           capture_output=True, timeout=20)
    if probe.returncode or probe.stdout.strip() != b"Trial configuration verified.":
        raise SystemExit("试用版自检失败，请用新版源码重新生成本机模板。")


def main():
    template = OUT / "消息桥.app"
    image = OUT / f"消息桥-{VERSION}-朋友试用.dmg"
    if image.exists():
        raise SystemExit("朋友试用版安装包已存在，请先保留或移走旧版。")
    if not template.is_dir():
        raise SystemExit("请把本机测试版“消息桥.app”放在 MessageBridge 源码文件夹旁边。")
    local = OUT.parent / "work/dmg-venv/bin/dmgbuild"
    builder = local if local.is_file() else shutil.which("dmgbuild")
    if not builder:
        raise SystemExit("发布工具缺少 dmgbuild，请参见源码目录的 README.md。")
    if not sys.stdin.isatty():
        raise SystemExit("请在本机交互式终端运行发布工具。")
    print("仅供消息桥发布者使用。请使用本应用已获准分发的 Telegram 应用凭据。")
    print("应用凭据会写入试用包，收件人可提取。不要填手机号、登录码、个人会话或 Webhook。")
    if input("确认应用凭据属于本项目且获准用于分发后，输入 YES 继续，直接回车退出。\n").strip() != "YES":
        return
    app_id = getpass.getpass("API ID（输入隐藏） ").strip()
    app_hash = getpass.getpass("API Hash（输入隐藏） ").strip()
    with tempfile.TemporaryDirectory(prefix="MessageBridge-") as d:
        target = Path(d) / "消息桥试用版.app"
        configure(template, target, app_id, app_hash)
        temp_image = Path(d) / image.name
        subprocess.run(["/bin/bash", HERE/"build-dmg.sh", target, temp_image, builder], check=True)
        shutil.move(str(temp_image), str(image))
    print("试用包已生成，没有上传或发送任何文件。")
    print(image)


if __name__ == "__main__":
    main()
