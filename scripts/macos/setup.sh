#!/bin/bash
# Run after the host preflight in run.sh. Never install into a user's Python.
set -euo pipefail
scripts=$(cd "$(dirname "$0")" && pwd -P)
base="$scripts/../../build/macos"
mkdir -p "$base/engine-build"
base=$(cd "$base" && pwd -P)
build="$base/engine-build"
unset VIRTUAL_ENV PYTHONHOME PYTHONPATH
export UV_CACHE_DIR="$build/cache" UV_NO_CONFIG=1 UV_PYTHON_INSTALL_DIR="$build/python"
uv="$build/tools/bin/uv"
if [[ ! -x "$uv" ]]; then
    python3 -I -m pip install --disable-pip-version-check --no-cache-dir \
        --target "$build/tools" --only-binary=:all: "uv==0.14.0"
fi
[[ "$("$uv" --version)" == "uv 0.14.0"* ]] || { echo "请执行 make clean 后重新准备工具。" >&2; exit 1; }

sync_env() {
    local dir="$1" lock="$2"
    if [[ ! -x "$dir/bin/python" ]]; then
        "$uv" venv --no-project -p "$interpreter" "$dir"
    fi
    "$dir/bin/python" -I -B -c 'import platform, sys
if (platform.machine(), sys.version_info[:3]) != (sys.argv[1], (3,13,18)):
    sys.exit("Unexpected Python environment. Run make clean and retry.")' "$cpu"
    "$uv" pip sync --python "$dir/bin/python" "$lock"
    "$uv" pip check --python "$dir/bin/python"
}
for cpu in arm64 x86_64; do
    platform=$cpu
    if [[ "$cpu" == arm64 ]]; then platform=aarch64; fi
    package="cpython-3.13.18-macos-$platform-none"
    interpreter="$build/python/$package/bin/python3.13"
    if [[ ! -x "$interpreter" ]]; then
        "$uv" python install --no-bin --install-dir "$build/python" "$package"
    fi
    sync_env "$build/build-$cpu" "$scripts/requirements-engine.txt"
    if [[ "$cpu" == arm64 ]]; then
        sync_env "$base/dmg" "$scripts/requirements-dmg.txt"
    fi
done
