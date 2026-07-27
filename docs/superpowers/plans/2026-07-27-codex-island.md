# Codex Island Implementation Plan (lean)

> Spec: `docs/superpowers/specs/2026-07-27-codex-island-design.md`

## Goal

Local macOS notch app: compact always-on weekly%/running, expanded quota bars (percent only) + 24h tokens/$ + running titles. No network. Verify with `swift test` + live CLI smoke before deliver.

## Constraint

No full Xcode on this machine — ship as **SwiftPM** (`CodexIslandCore` + `CodexIslandApp`) and `scripts/package-app.sh` for a `.app` bundle. Notch via lightweight **NSPanel** (DynamicNotchKit needs Xcode SwiftUI macros unavailable under CLT).

## Tasks

1. **Core models + collectors** — Quota / Tokens / Tasks parsers matching `codex_usage_mobile`; fixture unit tests.
2. **Poll loop + snapshot store** — 10s refresh, MainActor publish.
3. **App shell** — menu bar (`LSUIElement`), Settings paths, Refresh/Quit.
4. **Island UI** — custom NSPanel compact/expanded; no `resetsAt` UI.
5. **Verify** — `swift run CodexIslandSmoke`; live CodexBar history + CLI; build + package `.app`.

## Out of scope

Atoll fork, remote API, reset countdown, charts, completed/seen.
