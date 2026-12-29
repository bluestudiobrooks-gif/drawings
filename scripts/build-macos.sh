#!/bin/bash
# Compila artifacts/Drawings Preview.app. ARCHS="arm64 x86_64" genera un binario universal.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ARCHS="${ARCHS:-$(uname -m)}"
APP="$ROOT/artifacts/Drawings Preview.app"
BUILD="$ROOT/.build"
if ! SDK="$(xcrun --sdk macosx --show-sdk-path 2>/dev/null)"; then
  printf 'Hace falta Xcode, o sus herramientas de línea de comandos (xcode-select --install).\n' >&2
  exit 1
fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$BUILD"
cd "$ROOT"   # rutas relativas: el binario no guarda la carpeta de quien compila
SLICES=(); PIDS=()
for arch in $ARCHS; do
  xcrun --sdk macosx swiftc "${DRAWINGS_SWIFT_OPTIMIZATION:--O}" -swift-version 5 -parse-as-library -target "$arch-apple-macos14.0" \
    -sdk "$SDK" -module-cache-path "$BUILD/module-cache-$arch" -file-prefix-map "$ROOT=." \
    -framework SwiftUI -framework AppKit -framework PDFKit -framework CryptoKit -framework CoreText -framework SceneKit \
    apps/macos/Sources/*.swift -o "$BUILD/DrawingsPilot-$arch" &
  PIDS+=($!)
  SLICES+=("$BUILD/DrawingsPilot-$arch")
done
for pid in "${PIDS[@]}"; do wait "$pid"; done
xcrun lipo -create "${SLICES[@]}" -output "$APP/Contents/MacOS/DrawingsPilot"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>DrawingsPilot</string>
<key>CFBundleIdentifier</key><string>studio.drawings.preview</string>
<key>CFBundleName</key><string>Drawings Preview</string>
<key>CFBundleDisplayName</key><string>Drawings Preview</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.2.0</string>
<key>CFBundleVersion</key><string>2</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
"$APP/Contents/MacOS/DrawingsPilot" --generate-fixtures "$APP/Contents/Resources"
python3 "$ROOT/scripts/generate-demo-models.py" "$APP/Contents/Resources/Models"
cp "$ROOT/LICENSE" "$APP/Contents/Resources/LICENSE.txt"
/usr/bin/codesign --force --sign - "$APP"
printf 'Aplicación compilada: %s\n' "$APP"
