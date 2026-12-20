#!/bin/bash
# Prepare environments with make setup first.
set -euo pipefail
scripts=$(cd "$(dirname "$0")" && pwd -P)
project=$(cd "$scripts/../.." && pwd -P)
base="$project/build/macos"
out="$base/runtime"
build="$base/engine-build"
mkdir -p "$out"
unset VIRTUAL_ENV PYTHONHOME PYTHONPATH
for cpu in arm64 x86_64; do
    printf 'Building MessageBridge worker for %s\n' "$cpu"
    py="$build/build-$cpu/bin/python"
    [[ -x "$py" ]] || { echo "Run make setup first." >&2; exit 1; }
    # Only stage the standalone worker. Never collect a home directory, source
    # checkout, system site-packages, legacy virtual environment or user data.
    stage="$build/stage-$cpu"
    mkdir -p "$stage"
    cp "$project/engine/bridge.py" "$project/engine/proxy_control.py" "$stage/"
    (
        cd "$stage"
        export PYINSTALLER_CONFIG_DIR="$build/cache-pyi-$cpu"
        "$py" -I -B -m PyInstaller --clean --noconfirm --log-level WARN \
            --onedir --console --noupx --name bridge --target-arch "$cpu" \
            --collect-data certifi --exclude-module tkinter --exclude-module setuptools \
            --exclude-module pytest bridge.py
    )
    "$py" -I -B "$scripts/verify-engine.py" "$stage/dist/bridge" "$cpu"
    "$py" -I -B "$scripts/engine-notices.py" "$build" "$out/ENGINE-NOTICES.txt"
    "$py" -I -B - "$stage/dist/bridge" "$out/$cpu" <<'PY'
from pathlib import Path
import shutil
import sys
import tempfile
src, dst = map(Path, sys.argv[1:])
if dst.is_symlink() or (dst.exists() and (not dst.is_dir() or
        {p.name for p in dst.iterdir()} - {"bridge", "_internal", ".DS_Store"})):
    raise SystemExit(f"Not a dedicated engine output directory: {dst}")
with tempfile.TemporaryDirectory(prefix=".staging-", dir=dst.parent) as tmp:
    staged = Path(tmp) / "new"
    previous = Path(tmp) / "prev"
    shutil.copytree(src, staged, symlinks=True)
    if dst.exists():
        dst.rename(previous)
    try:
        staged.rename(dst)
    except BaseException:
        if previous.exists():
            previous.rename(dst)
        raise
print("Runtime ready:", dst)
PY
done
