#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
swift build -c release --product CodexIsland
BIN="$ROOT/.build/release/CodexIsland"
APP="$ROOT/dist/CodexIsland.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/zhumi"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>CodexIsland</string>
  <key>CFBundleIdentifier</key>
  <string>xin.dwy520ryj.CodexIsland</string>
  <key>CFBundleName</key>
  <string>Codex Island</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.2.0</string>
  <key>CFBundleVersion</key>
  <string>2</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST
cp "$BIN" "$APP/Contents/MacOS/CodexIsland"
chmod +x "$APP/Contents/MacOS/CodexIsland"
cp -R "$ROOT/Sources/CodexIslandApp/Resources/zhumi/." "$APP/Contents/Resources/zhumi/"
# Also copy SPM resource bundle if present (Bundle.module).
if compgen -G "$ROOT/.build/release/CodexIsland_CodexIslandApp.bundle" > /dev/null; then
  cp -R "$ROOT/.build/release/CodexIsland_CodexIslandApp.bundle" "$APP/Contents/Resources/"
elif compgen -G "$ROOT/.build/arm64-apple-macosx/release/CodexIsland_CodexIslandApp.bundle" > /dev/null; then
  cp -R "$ROOT/.build/arm64-apple-macosx/release/CodexIsland_CodexIslandApp.bundle" "$APP/Contents/Resources/"
fi
echo "Built $APP"
