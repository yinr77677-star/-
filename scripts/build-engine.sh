#!/bin/bash
# macOS, Xcode Command Line Tools. For both builds use Apple Silicon with Rosetta.
# Usage: scripts/build-engine.sh [output-directory] [all|arm64|x86_64]
# Each target directory contains bridge and its private _internal directory.
set -euo pipefail
scripts=$(cd "$(dirname "$0")" && pwd)
project=$(cd "$scripts/.." && pwd)
if [[ "$(basename "$(dirname "$project")")" == "outputs" ]]; then
    base="$(cd "$project/../.." && pwd)/work"
else
    base="$project/build"
fi
out=${1:-"$base/runtime"}
build=${ENGINE_BUILD_DIR:-"$base/engine-build"}
case "${2:-all}" in
    all) archs=(arm64 x86_64) ;;
    arm64|x86_64) archs=("$2") ;;
    *) echo "Usage: $0 [output-directory] [all|arm64|x86_64]" >&2; exit 2 ;;
esac
mkdir -p "$out" "$build"
out=$(cd "$out" && pwd)
build=$(cd "$build" && pwd)

# Keep Python, caches, venv and all build-time modules outside the release tree.
uv=${UV_BIN:-"$build/tools/bin/uv"}
if [[ ! -x "$uv" ]]; then
    if command -v uv >/dev/null; then
        uv=$(command -v uv)
    else
        python3 -I -m pip install --disable-pip-version-check --no-cache-dir \
            --target "$build/tools" --only-binary=:all: "uv==0.14.0"
        uv="$build/tools/bin/uv"
    fi
fi
export UV_CACHE_DIR="$build/cache" UV_NO_CONFIG=1
unset VIRTUAL_ENV PYTHONHOME PYTHONPATH
for cpu in "${archs[@]}"; do
    printf 'Building MessageBridge worker for %s\n' "$cpu"
    platform=$cpu
    if [[ "$cpu" == arm64 ]]; then platform=aarch64; fi
    package="cpython-3.13.18-macos-$platform-none"
    interpreter="$build/python/$package/bin/python3.13"
    if [[ ! -x "$interpreter" ]]; then
        "$uv" python install --no-bin --install-dir "$build/python" "$package"
    fi
    venv="$build/build-$cpu"
    py="$venv/bin/python"
    if [[ ! -x "$py" ]]; then
        "$uv" venv --no-project -p "$interpreter" "$venv"
    fi
    "$py" -I -B -c 'import platform,sys; assert platform.machine()==sys.argv[1] and sys.version_info[:3]==(3,13,18)' "$cpu"
    "$uv" pip sync --python "$py" "$scripts/requirements-engine.txt"
    "$uv" pip check --python "$py"

    # Only stage the standalone worker. Never collect a home directory, source
    # checkout, system site-packages, legacy virtual environment or user data.
    stage="$build/stage-$cpu"
    mkdir -p "$stage"
    cp "$project/engine/bridge.py" "$stage/bridge.py"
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
