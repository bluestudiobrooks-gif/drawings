#!/bin/bash
# Crea artifacts/Drawings-Preview-macOS.zip (Apple silicon + Intel) para adjuntarlo a una release.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ARCHS="arm64 x86_64" "$ROOT/scripts/build-macos.sh"
"$ROOT/scripts/test.sh"
ZIP="$ROOT/artifacts/Drawings-Preview-macOS.zip"
rm -f "$ZIP"
/usr/bin/ditto -c -k --norsrc --keepParent "$ROOT/artifacts/Drawings Preview.app" "$ZIP"
shasum -a 256 "$ZIP" | sed "s|$ROOT/artifacts/||"
