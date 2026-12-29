#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/artifacts/Drawings Preview.app"
[ -x "$APP/Contents/MacOS/DrawingsPilot" ] || /bin/bash "$ROOT/scripts/build-macos.sh"
export DRAWINGS_DATA_DIR="$ROOT/preview-data"
exec "$APP/Contents/MacOS/DrawingsPilot"
