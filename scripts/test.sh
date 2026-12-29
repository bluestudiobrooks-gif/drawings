#!/bin/bash
# Pruebas de biblioteca, exportación, medición y modelos sobre la aplicación ya compilada.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/artifacts/Drawings Preview.app/Contents"
"$APP/MacOS/DrawingsPilot" --self-test & LIBRARY=$!
"$APP/MacOS/DrawingsPilot" --models-self-test "$APP/Resources/Models"
wait "$LIBRARY"
