"""Build a standalone guide from the checked-in HTML and demo images."""
import base64
from pathlib import Path
import re

root = Path(__file__).resolve().parents[2]
docs = root / "docs"
html = (docs / "guide.html").read_text(encoding="utf-8")
for token, name in dict(ICON="icon", PANEL="panel", NIGHT="night", FAVORITES="favorites",
                        GUARD="protection", HISTORY="history").items():
    data = (docs / "images" / (name + ".png")).read_bytes()
    marker = token + "_SRC"
    if marker not in html or not data.startswith(b"\x89PNG\r\n\x1a\n"):
        raise SystemExit(f"Invalid guide input: {name}")
    html = html.replace(marker, "data:image/png;base64," + base64.b64encode(data).decode("ascii"))
if re.search(r"\b[A-Z_]+_SRC\b", html):
    raise SystemExit("Unresolved image in guide")
target = root / "dist/macos/消息桥-使用指南.html"
target.parent.mkdir(parents=True, exist_ok=True)
target.write_text(html, encoding="utf-8")
print(target)
