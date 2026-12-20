from pathlib import Path
import base64, sys
project = Path(__file__).resolve().parent.parent
template = (project / "docs/guide.html").read_text(encoding="utf8")
images = dict(ICON_SRC=sys.argv[1], PANEL_SRC=sys.argv[2], NIGHT_SRC=sys.argv[3],
              FAVORITES_SRC=Path(sys.argv[2]).with_name("favorites.png"),
              GUARD_SRC=Path(sys.argv[2]).with_name("protection.png"),
              HISTORY_SRC=Path(sys.argv[2]).with_name("history.png"))
for key,path in images.items():
    template = template.replace(key, 'data:image/png;base64,'+base64.b64encode(Path(path).read_bytes()).decode('ascii'))
Path(sys.argv[4]).write_text(template, encoding='utf8')
