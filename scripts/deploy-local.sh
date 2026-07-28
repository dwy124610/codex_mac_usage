#!/usr/bin/env bash
# Package Codex Island and install to /Applications, then restart.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

"$ROOT/scripts/package-app.sh"

APP_SRC="$ROOT/dist/CodexIsland.app"
APP_DST="/Applications/CodexIsland.app"

if [[ ! -d "$APP_SRC" ]]; then
  echo "error: missing $APP_SRC" >&2
  exit 1
fi

# Quit running instance (LSUIElement — kill is more reliable than osascript).
if pgrep -x CodexIsland >/dev/null 2>&1; then
  pkill -x CodexIsland || true
  # Wait briefly for the process to exit so we can overwrite the bundle.
  for _ in $(seq 1 20); do
    pgrep -x CodexIsland >/dev/null 2>&1 || break
    sleep 0.1
  done
fi

rm -rf "$APP_DST"
cp -R "$APP_SRC" "$APP_DST"
open "$APP_DST"
echo "Deployed and launched $APP_DST"
