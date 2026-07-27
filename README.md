# Codex Island

Lightweight macOS Dynamic Island for local Codex quota, reset countdown, 24h tokens/cost, running tasks, and Zhumi pet — styled after the mobile Scriptable widget.

## Requirements

- macOS 14+
- CodexBar (history + `CodexBarCLI`)
- Local `~/.codex` sessions

No network required at runtime (pet PNGs are bundled).

## Build & run

```bash
chmod +x scripts/package-app.sh
./scripts/package-app.sh
open dist/CodexIsland.app
```

## UI

- **Default:** weekly %, live reset countdown, Zhumi (图2)
- **Expanded (hover):** metric cards + running task list (图3)
- **Menu:** Refresh / Expand / Settings（含开机自启动）/ Quit

First launch enables login item via `SMAppService` (可在设置里关闭).

## Verify

```bash
swift run CodexIslandSmoke
```
