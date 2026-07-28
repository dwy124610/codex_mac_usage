# Usage Dashboard Redesign Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show consistent 1h, today, and 24h usage with cache hit rates in a shared compact/expanded overview, then add trends and task details only in expanded mode.

**Architecture:** Normalize source-specific events into mutually exclusive token buckets and aggregate them into one `SourceUsageStatistics` snapshot per source. `UnifiedSnapshot` merges these statistics field-by-field, while one reusable SwiftUI overview renders both island states.

**Tech Stack:** Swift 6, SwiftUI, Swift Charts, AppKit, SwiftPM smoke tests.

## Global Constraints

- macOS 14+ with no new third-party dependency.
- CC Switch is a reconciliation reference only.
- Codex is gold and OpenCode is blue everywhere.
- Compact and expanded widths are both 480pt.
- Any collector operation over 3 seconds must be optimized; if still slow, it needs asynchronous task handling, in-app completion/failure notification, and logs.

---

### Task 1: Canonical window statistics

**Files:**
- Modify: `Sources/CodexIslandCore/Models.swift`
- Modify: `Sources/CodexIslandCore/TokensCollector.swift`
- Modify: `Sources/CodexIslandCore/UnifiedModels.swift`
- Modify: `Sources/CodexIslandCore/OpenCode/OpenCodeCollector.swift`
- Test: `Sources/CodexIslandSmoke/main.swift`

**Interfaces:**
- Produces `UsageMetrics`, `UsageTrendPoint`, and `SourceUsageStatistics`.
- Adds `usageStatistics` to `SourceSnapshot`.

- [ ] Add failing smoke assertions for mutually exclusive token totals, cache hit rate, natural-day boundaries, request count, and 1h/24h trends.
- [ ] Run `rtk swift run CodexIslandSmoke` and confirm failures are caused by missing statistics types.
- [ ] Implement Codex and OpenCode normalization and aggregation using one observation time.
- [ ] Run `rtk swift run CodexIslandSmoke` and confirm all checks pass.

### Task 2: Unified source aggregation

**Files:**
- Modify: `Sources/CodexIslandCore/UnifiedModels.swift`
- Test: `Sources/CodexIslandSmoke/main.swift`

**Interfaces:**
- Produces `UnifiedSnapshot.combinedUsageStatistics`.

- [ ] Add failing assertions proving combined metrics are field sums and combined hit rate is recomputed from tokens rather than averaged.
- [ ] Run the smoke executable and confirm the new assertions fail.
- [ ] Implement combined window aggregation without changing per-source data.
- [ ] Run the smoke executable and confirm all checks pass.

### Task 3: Shared overview UI

**Files:**
- Modify: `Sources/CodexIslandApp/IslandViews.swift`
- Modify: `Sources/CodexIslandApp/NotchController.swift`
- Modify: `Sources/CodexIslandCore/PetAndFormat.swift`
- Test: `Sources/CodexIslandSmoke/main.swift`

**Interfaces:**
- Produces `UsageOverviewView`, used verbatim by compact and expanded island views.

- [ ] Add failing formatter and Zhumi-state assertions.
- [ ] Run the smoke executable and confirm expected failures.
- [ ] Implement K/M/B formatting, stable Zhumi state selection, fixed source rows, three period cells, hit rates, quotas, and task counts.
- [ ] Set compact and expanded widths to 480pt and prevent data-dependent row insertion.
- [ ] Run the smoke executable and confirm all checks pass.

### Task 4: Expanded trend and task details

**Files:**
- Modify: `Sources/CodexIslandApp/UsageChartView.swift`
- Modify: `Sources/CodexIslandApp/IslandViews.swift`
- Test: `Sources/CodexIslandSmoke/main.swift`

**Interfaces:**
- Consumes `SourceUsageStatistics.lastHourTrend` and `last24HoursTrend`.
- Produces a fixed-height 1h/24h selector and source-filtered chart.

- [ ] Add failing trend-bucket assertions for both periods and source colors.
- [ ] Run the smoke executable and confirm expected failures.
- [ ] Implement the fixed-height trend selector and append running-task details beneath the shared overview.
- [ ] Run the smoke executable and confirm all checks pass.

### Task 5: Package and visual verification

**Files:**
- Modify only if verification exposes a root-cause defect.

- [ ] Run `rtk swift run CodexIslandSmoke`.
- [ ] Run `rtk bash scripts/package-app.sh`.
- [ ] Launch the packaged app and inspect compact and expanded states through Computer Use.
- [ ] Verify width stability, no blank region, Zhumi visibility, three periods, hit rates, source colors, trend switching, zero/error states, and task details.
- [ ] Run `rtk git diff --check` and inspect the final diff.

