# Usage Dashboard Redesign

Date: 2026-07-28

## Purpose

Unify Codex and OpenCode usage semantics, align the natural-day Codex totals with CC Switch, and redesign the island so compact and expanded states share the same stable overview.

## Approved behavior

- Compact and expanded states use the exact same overview component.
- The overview always shows Codex and enabled OpenCode as separate, color-coded rows.
- Each source row shows rolling 1h, today, rolling 24h, cache hit rate, weekly quota, and running-task count.
- Zhumi is always visible on the right. It is working when tasks are active, waiting during initial calibration, attentive only when all sources are unavailable, and idle otherwise.
- Expanded state adds only the 1h/24h trend chart and running-task details below the shared overview.
- Compact and expanded widths are fixed at 480pt. Expanded height is fixed around 408pt; data availability must not resize the panel.
- Refreshes retain the previous snapshot, use monospaced fixed-width values, and do not animate number changes.

## Usage semantics

CC Switch is a reconciliation reference, not another source.

The canonical mutually exclusive token buckets are:

```text
fresh input + cache read + cache write + output + reasoning = total
```

- Codex fresh input is raw input minus cached input and cache-write input. Codex total remains raw input plus raw output.
- OpenCode input, cache read, cache write, output, and reasoning are already separate.
- Cache hit rate is `cacheRead / (freshInput + cacheRead + cacheWrite)`. A zero denominator is unavailable, not 0%.
- Today is local-calendar start of day through the shared observation time.
- Rolling 1h and rolling 24h use the same observation time.
- Unknown cost is unavailable; it must not be presented as a reliable zero.

## Stable states

- An enabled source keeps its row when usage is zero or collection fails.
- Disabled OpenCode may be omitted because that is an explicit settings change, not live-data churn.
- Errors display `—`; zero usage displays `0`.
- Large values use K/M/B compact formatting.
- Codex remains gold and OpenCode remains blue in rows, trend series, badges, and task details.

## Acceptance

- A CC Switch fixture reconciles exactly with the Codex today rollup.
- Compact and expanded overview render from the same SwiftUI component.
- The panel expands vertically without changing width.
- Both trend periods are selectable without changing panel dimensions.
- Real packaged-app inspection confirms Zhumi, source colors, fixed rows, three periods, hit rates, chart, and task details.

