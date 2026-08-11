# Codex Island

> A Dynamic Island-style menu bar panel for macOS — real-time quota, tokens, cost, and running tasks for Codex / OpenCode / Grok.

[中文](README.md)

<p align="center">
  <img src="docs/screenshots/compact.png" width="480" alt="Compact view" />
</p>

## Features

- **Dynamic Island-style floating panel** pinned to the top of the screen — compact by default, expands on hover, never blocks your workspace.
- **Unified multi-source view**: Codex, OpenCode and Grok toggled individually; usage is merged automatically.
- **Live quota tracking**: weekly / 5-hour usage percentage with a live reset countdown (Codex).
- **Tokens & cost**: 24h token totals, estimated USD cost, and a full breakdown — fresh input / cache read / cache write / output / reasoning tokens, plus cache hit rate.
- **Per-model breakdown**: usage and share per model (sol / luna / terra / other).
- **Usage trends**: bucketed charts for the last 1 hour and 24 hours.
- **Running tasks**: tracked live from local sessions.
- **Zhumi pet**: a tiny desktop companion that reacts to collector state (idle / waiting / working / focused).
- **Global hotkey ⌃D**: show / hide the island from anywhere.
- **Launch at login**: registered automatically on first launch (disable it in Settings).
- **Resilient collectors**: when one collector fails, the last successful data is retained; other metrics stay unaffected.

## Supported Sources

| Source | What's shown | Where data comes from |
|--------|--------------|-----------------------|
| Codex | Quota, tokens, cost, running tasks | CodexBar history + `~/.codex` sessions |
| OpenCode | Tokens, cost (off by default, enable in Settings) | Local SQLite (auto-detected) |
| Grok | Tokens, cost | Grok Gateway billing API |

All data is read locally — no network access is required at runtime (pet images are bundled).

## UI

- **Compact (default)**: weekly usage %, reset countdown, Zhumi pet, 24h tokens / cost.
- **Expanded (hover)**: metric cards (today / last 1h / last 24h), per-model breakdown, usage charts, running task list.
- **Menu bar**: Refresh / Expand Island / Show-Hide Island (⌃D) / Settings… / Quit.

## Configuration

Click the menu bar icon → **Settings…** (⌘,). Three tabs:

### General

| Setting | Default | Description |
|---------|---------|-------------|
| Launch at login | On | Auto-start at login (SMAppService) |
| CodexBar history | `~/Library/Application Support/CodexBar/` | CodexBar history directory |
| CODEX_HOME | `~/.codex` | Codex sessions directory |
| CodexBarCLI | `~/bin/codexbar-cli` | CodexBar CLI tool |
| Poll interval (sec) | 30 | Collector poll interval, 5–60 s |

Click **Save & Refresh** to apply changes.

### OpenCode

| Setting | Description |
|---------|-------------|
| Database path | Leave empty for auto-detection (same as `opencode db path`), or click "Detect database path" |

### Display

- Toggles for Codex / OpenCode / Grok. Turning a source off stops its collectors immediately and hides it from the island; the panel height adapts.
- With all sources off, the island shows the pet only.

## Requirements

- macOS 14+
- Swift 6 (build)
- sqlite3 (`brew install sqlite3`)
- CodexBar (required for the Codex source)

## Build & Run

```bash
# Package into a .app (output: dist/CodexIsland.app)
./scripts/package-app.sh

# Open it
open dist/CodexIsland.app
```

### Lifecycle management

```bash
./scripts/start.sh start     # start
./scripts/start.sh stop      # stop
./scripts/start.sh restart   # restart
```

### Local deployment (development)

```bash
./scripts/deploy-local.sh    # build + install to /Applications + restart
```

### Verify

```bash
swift run CodexIslandSmoke
```

## Screenshots

<p align="center">
  <img src="docs/screenshots/expanded.png" width="640" alt="Expanded view" />
</p>

<p align="center">
  <img src="docs/screenshots/settings.png" width="480" alt="Settings panel" />
</p>

## License

TBD (to be added before open-sourcing).
