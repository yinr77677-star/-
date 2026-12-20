#!/bin/bash
# Tests use fixtures only. Never launch the user's installed application.
set -euo pipefail
cd "$(dirname "$0")/../.."
base="$(pwd -P)/build/macos"
tests="$base/tests"
mkdir -p "$tests/ModuleCache"
sdk=$(xcrun --sdk macosx --show-sdk-path)
sources=()
for file in clients/macos/Sources/*.swift; do
    [[ "$file" == */main.swift ]] || sources+=("$file")
done
for cpu in arm64 x86_64; do
    echo "=== Python · $cpu ==="
    py="$base/engine-build/build-$cpu/bin/python"
    "$py" -I -B scripts/test-engine.py
    "$py" -I -B engine/bridge.py --self-test
    echo "=== Swift · $cpu ==="
    xcrun --sdk macosx swiftc -sdk "$sdk" -target "$cpu-apple-macosx13.0" \
        -module-name MessageBridgeTests -module-cache-path "$tests/ModuleCache" \
        "${sources[@]}" clients/macos/Tests/*.swift -o "$tests/view-tests-$cpu"
    /usr/bin/arch "-$cpu" "$tests/view-tests-$cpu"
done
