"""Optional release-only application configuration, never user data."""

import json
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def inject(directory: Path) -> None:
    target = directory / "Application.json"
    if (
        directory.name != "MessageBridge"
        or directory.is_symlink()
        or not directory.is_dir()
    ):
        raise SystemExit("Expected the staged MessageBridge directory")
    if target.is_symlink() or target.exists():
        raise SystemExit("Use an empty staging directory")
    source = os.getenv("MESSAGEBRIDGE_CONFIG")
    if not source:
        return
    if os.getenv("CI") or os.getenv("GITHUB_ACTIONS"):
        raise SystemExit("CI may only build unconfigured artifacts")
    path = Path(source)
    if (
        not path.is_absolute()
        or path.resolve().is_relative_to(ROOT)
        or not path.is_file()
        or path.stat().st_size > 1024
    ):
        raise SystemExit("Expected an external, authorized application JSON file")
    try:
        value = json.loads(path.read_bytes())
        if (
            type(value) is not dict
            or set(value) != {"api_id", "api_hash"}
            or type(value["api_id"]) is not int
            or not 0 < value["api_id"] < 2**31
            or type(value["api_hash"]) is not str
            or not re.fullmatch("[0-9a-fA-F]{32}", value["api_hash"])
        ):
            raise ValueError
    except (UnicodeError, ValueError):
        raise SystemExit("Invalid application configuration") from None
    with target.open("x", encoding="utf-8") as output:
        json.dump(value, output)


if __name__ == "__main__":
    inject(Path(sys.argv[1]))
