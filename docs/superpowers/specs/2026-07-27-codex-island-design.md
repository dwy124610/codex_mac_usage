# Codex Island Design

Date: 2026-07-27

## Purpose

Ship a standalone, lightweight macOS Dynamic Island (notch) app that shows local Codex quota usage, rolling consumption, and running-task status at a glance—without a network API and without forking Atoll (GPL).

## Decisions (approved)

| Decision | Choice |
|----------|--------|
| Product shape | Independent lightweight Dynamic Island app |
| Data source | Local direct read (same sources as `codex_usage_mobile` agent) |
| Island UX | Compact always-on; expand on hover/click |
| Quota UI | Show **5h / weekly used % only** — **no `resetsAt`, no reset countdown** |
| Notch plumbing | DynamicNotchKit (MIT), not a custom NSPanel and not Atoll source |
| License | MIT |

## Non-goals (v1)

- Forking or copying Atoll / Boring.Notch GPL code
- Remote ingest, SSE, Scriptable, or `READ_TOKEN`
- Calling ChatGPT `wham/usage` or reading Codex `auth.json` for quota
- Trend charts, history, completed-task “seen” acknowledgement
- iOS Live Activity / WidgetKit
- Full dashboard parity with `codex_usage_mobile` web UI

## Architecture

```
┌─ Codex Island (menu bar + notch) ─────────────────────┐
│  Poll ~10s                                            │
│  QuotaCollector  → CodexBar history JSON              │
│  TokensCollector → ~/.codex/**/*.jsonl                │
│  TasksCollector  → CodexBarCLI sessions --json        │
│           ↓                                           │
│  IslandSnapshot (in-memory)                           │
│           ↓                                           │
│  DynamicNotchKit: compact / expanded SwiftUI          │
│  Menu bar: status, Refresh, Settings, Quit            │
└───────────────────────────────────────────────────────┘
```

No server process. Optional path overrides live in UserDefaults / Settings.

## Components

### App shell
- Menu-bar-only app (LS Dock icon), launch at login optional via Settings.
- Owns the notch controller lifecycle and the poll loop on a background queue; publishes snapshots on the main actor.

### Collectors (local)
- **Quota**: read `~/Library/Application Support/com.steipete.codexbar/history/codex.json`. Map `session`/`windowMinutes==300` → five_hour; `weekly`/`10080` → weekly. Keep entries fresh within 15 minutes (same freshness rule as the Go agent). Surface **`usedPercent` only** in the UI model; ignore `resetsAt` for display and product requirements.
- **Tokens**: incremental parse of `~/.codex/sessions/**/*.jsonl` and archived session JSONL for `token_count` / model metadata; compute rolling 24h input/cached/output/total tokens and estimated USD; mark `costPartial` when pricing is incomplete.
- **Tasks**: invoke `/Applications/CodexBar.app/Contents/Helpers/CodexBarCLI sessions --json` (overridable). Treat a session as running when last activity ≤ 120s. Titles sanitized (no paths/emails; max 80 runes)—display only running tasks in the island.

Collector failures are independent: one source error must not blank the others. Missing CodexBar yields quota “—” while tokens/tasks still update when possible.

### Island UI
- **Compact**
  - Leading: weekly used % (primary)
  - Trailing: running task count `N`; if `N==0`, show five_hour used % instead
- **Expanded**
  - Five-hour and weekly progress bars with used % labels (**no reset text**)
  - 24h tokens and estimated `$` (`~` prefix when `costPartial`)
  - Up to 3 running task titles
  - Freshness strip: Live (&lt;30s) / Stale (30–90s) / Missing (≥90s or never) based on last successful poll of *any* collector that produced usable data
- Interaction: hover or click expands; click-away / mouse leave collapses (kit defaults + light tuning).
- Motion: brief expand/collapse and value change; honor Reduce Motion.

### Settings (menu)
- Override paths: CodexBar history, `CODEX_HOME`, CodexBarCLI
- Poll interval (default 10s; clamp e.g. 5–60s)
- Launch at login
- Manual Refresh

## Data model (v1 snapshot)

Align field names with the mobile widget subset where practical, minus reset presentation:

```text
IslandSnapshot
  observedAt
  quota.windows[]: kind (five_hour|weekly), usedPercent   // no resetsAt in UI contract
  rollingUsage: input/cached/output/total tokens, estimatedUSD, costPartial
  tasks[]: id, title?, status=running, startedAt
  taskCounts.running
  health: per-collector ok|error + optional machine code
```

Internal parsers may still see `resetsAt` in CodexBar JSON for freshness validation if needed; the app must not show or require it.

## Dependencies

- macOS 14+
- SwiftUI + AppKit bridge as needed for menu bar
- [DynamicNotchKit](https://github.com/MrKai77/DynamicNotchKit) (MIT) for notch/floating window
- No other heavy frameworks

## Failure behavior

- Corrupt / missing history → quota unavailable, other collectors continue
- CLI missing / non-zero → tasks unavailable; compact trailing falls back to five_hour %
- Empty sessions dir → zero tokens, not a hard crash
- No hardware notch → DynamicNotchKit floating style (still show compact/expanded content as supported)

## Success criteria

1. On a notched MacBook, compact island stays visible and shows weekly % plus running count or five_hour %.
2. Expanded view shows both quota bars (percent only), 24h consumption, and up to 3 running titles—**never** reset countdown.
3. Starting/stopping a Codex session updates running count within one poll interval (~10s).
4. Works offline with no tokens or API configuration.
5. Does not depend on Atoll being installed.

## Repository layout (target)

```text
codex_usage_mac/
  CodexIsland/                 # app sources
    App/
    Island/
    Collectors/
    Models/
    Settings/
  CodexIsland.xcodeproj        # or SPM app package equivalent
  docs/superpowers/specs/
  README.md
```

## Relationship to other projects

- **codex_usage_mobile**: source of collector contracts and freshness/task rules; this app does not replace the agent/server/dashboard.
- **Atoll**: UX reference only (notch expand/collapse, gauge density). Implementation is original + DynamicNotchKit; no Atoll source trees.
