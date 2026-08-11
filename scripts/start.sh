#!/usr/bin/env bash
# Manage the Codex Usage app lifecycle: start / stop / restart.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_INSTALLED="/Applications/CodexUsage.app"
APP_LOCAL="$ROOT/dist/CodexUsage.app"

pick_app() {
  if [[ -d "$APP_INSTALLED" ]]; then
    echo "$APP_INSTALLED"
  elif [[ -d "$APP_LOCAL" ]]; then
    echo "$APP_LOCAL"
  else
    echo "" >&2
    return 1
  fi
}

is_running() {
  pgrep -x CodexUsage >/dev/null 2>&1
}

cmd_start() {
  local app
  if is_running; then
    echo "Codex Usage already running (pid $(pgrep -x CodexUsage | head -1))"
    return 0
  fi
  if ! app="$(pick_app)"; then
    echo "error: no app found at $APP_INSTALLED or $APP_LOCAL" >&2
    echo "hint: run ./scripts/package-app.sh first" >&2
    exit 1
  fi
  echo "Starting $app"
  open "$app"
  for _ in $(seq 1 20); do
    is_running && break
    sleep 0.1
  done
  if is_running; then
    echo "Started (pid $(pgrep -x CodexUsage | head -1))"
  else
    echo "warning: app did not appear within 2s" >&2
  fi
}

cmd_stop() {
  if ! is_running; then
    echo "Codex Usage not running"
    return 0
  fi
  echo "Stopping Codex Usage (pid $(pgrep -x CodexUsage | head -1))"
  pkill -x CodexUsage || true
  for _ in $(seq 1 20); do
    is_running || break
    sleep 0.1
  done
  if is_running; then
    echo "warning: process still running" >&2
    return 1
  fi
  echo "Stopped"
}

cmd_restart() {
  cmd_stop
  cmd_start
}

case "${1:-}" in
  start)   cmd_start ;;
  stop)    cmd_stop ;;
  restart) cmd_restart ;;
  *)
    echo "usage: $0 {start|stop|restart}" >&2
    exit 1
    ;;
esac
