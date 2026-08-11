#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
swift build -c release --product CodexUsage
BIN="$ROOT/.build/release/CodexUsage"
APP="$ROOT/dist/CodexUsage.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/zhumi"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>CodexUsage</string>
  <key>CFBundleIdentifier</key>
  <string>xin.dwy520ryj.CodexUsage</string>
  <key>CFBundleName</key>
  <string>Codex Usage</string>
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
cp "$BIN" "$APP/Contents/MacOS/CodexUsage"
chmod +x "$APP/Contents/MacOS/CodexUsage"
cp -R "$ROOT/Sources/CodexUsageApp/Resources/zhumi/." "$APP/Contents/Resources/zhumi/"
# Also copy SPM resource bundle if present (Bundle.module).
if compgen -G "$ROOT/.build/release/CodexUsage_CodexUsageApp.bundle" > /dev/null; then
  cp -R "$ROOT/.build/release/CodexUsage_CodexUsageApp.bundle" "$APP/Contents/Resources/"
elif compgen -G "$ROOT/.build/arm64-apple-macosx/release/CodexUsage_CodexUsageApp.bundle" > /dev/null; then
  cp -R "$ROOT/.build/arm64-apple-macosx/release/CodexUsage_CodexUsageApp.bundle" "$APP/Contents/Resources/"
fi
echo "Built $APP"
