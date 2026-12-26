#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
arch="${MMVIEWER_ARCHS:-arm64;x86_64}"
cmake -S . -B build-macos -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=ON -DCMAKE_OSX_ARCHITECTURES="$arch" -DCMAKE_OSX_DEPLOYMENT_TARGET=12.0
cmake --build build-macos --parallel
if [[ "${1:-}" == "--test" ]]; then
    ctest --test-dir build-macos --output-on-failure
fi
mkdir -p dist
# ビルド成果物だけを置換し、利用者のセッションには触れない。
ditto build-macos/MMViewer.app dist/MMViewer.app
codesign --force --deep --sign - dist/MMViewer.app
printf '作成しました: %s/dist/MMViewer.app\n' "$root"
