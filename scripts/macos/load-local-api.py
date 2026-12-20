"""Copy only the two application fields from an existing config to local Keychain.
Usage: python3 scripts/macos/load-local-api.py /path/to/消息桥.app /path/to/local-config
Never embeds anything in a bundle. Never copies login data.
"""
import json
import re
import subprocess
import sys
from pathlib import Path

def app_pair(path):
    values = {}
    with path.open(encoding="utf-8-sig") as f:
        for line in f:
            m = re.fullmatch(r"""\s*(?:export\s+)?TELEGRAM_(API_ID|API_HASH)\s*=\s*['"]?([a-zA-Z0-9]+)['"]?\s*(?:#.*)?""", line)
            if m:
                values[m[1].lower()] = m[2]
    if (not re.fullmatch("[0-9]{1,10}", values.get("api_id", ""))
            or not re.fullmatch("[a-fA-F0-9]{32}", values.get("api_hash", ""))):
        raise SystemExit("Missing application credentials.")
    values["api_id"] = int(values["api_id"])
    return json.dumps(values).encode("ascii")

if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    app = Path(sys.argv[1]).resolve()
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", app], check=True)
    agent = app / "Contents/MacOS/MessageBridge"
    subprocess.run([agent, "--install-local-api"], input=app_pair(Path(sys.argv[2])), check=True)
