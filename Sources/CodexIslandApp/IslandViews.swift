import SwiftUI
import CodexIslandCore

private extension View {
    func islandReadable() -> some View {
        shadow(color: .black.opacity(0.8), radius: 1.8, y: 0.7)
    }
}

struct CompactIslandView: View {
    @ObservedObject var store: IslandStore

    var body: some View {
        UsageOverviewView(store: store)
            .padding(6)
    }
}

/// The stable overview shared verbatim by compact and expanded states.
struct UsageOverviewView: View {
    @ObservedObject var store: IslandStore

    var body: some View {
        let snapshot = store.snapshot
        let sources = overviewSources
        let allUnavailable = sources.allSatisfy {
            !usageAvailable(snapshot.sources[$0])
        }
        let pet = PetResolver.resolve(
            running: snapshot.runningCount,
            calibrating: store.isCalibrating,
            allSourcesUnavailable: allUnavailable
        )

        VStack(spacing: 5) {
            weeklyResetBanner

            HStack(spacing: 8) {
                VStack(spacing: 3) {
                    overviewHeader
                    ForEach(sources, id: \.self) { source in
                        sourceRow(
                            source: source,
                            snapshot: snapshot.sources[source]
                        )
                    }
                }
                .frame(maxWidth: .infinity)

                Rectangle()
                    .fill(IslandTheme.gold.opacity(0.22))
                    .frame(width: 1, height: 88)

                ZStack(alignment: .topTrailing) {
                    PetView(state: pet)
                        .frame(width: 86, height: 86)
                    if snapshot.runningCount > 0 {
                        Text("\(snapshot.runningCount)")
                            .font(.system(size: 9, weight: .black, design: .rounded))
                            .foregroundStyle(.black)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(IslandTheme.goldBright, in: Circle())
                    }
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .frame(width: 468)
        .frame(minHeight: 134)
        .background(
            IslandTheme.card.opacity(0.72),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(IslandTheme.gold.opacity(0.15), lineWidth: 0.6)
        )
    }

    private var overviewSources: [UsageSource] {
        var sources: [UsageSource] = [.codex]
        if store.openCodeEnabled { sources.append(.opencode) }
        if store.grokEnabled { sources.append(.grok) }
        return sources
    }

    private var weeklyResetBanner: some View {
        let reset = earliestWeeklyReset
        return HStack(spacing: 6) {
            Text("周重置")
                .font(.system(size: 9, weight: .semibold, design: .rounded))
                .foregroundStyle(IslandTheme.muted.opacity(0.78))
            Text(reset.map { ResetFormatting.countdownDHM($0, now: store.now) } ?? "—")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(IslandTheme.goldBright)
                .monospacedDigit()
                .islandReadable()
            if let reset {
                Text(ResetFormatting.resetDateLabel(reset))
                    .font(.system(size: 8, weight: .medium, design: .rounded))
                    .foregroundStyle(IslandTheme.muted.opacity(0.55))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
    }

    /// Soonest upcoming weekly reset among enabled sources with healthy quota.
    private var earliestWeeklyReset: Date? {
        let snapshot = store.snapshot
        let now = store.now
        return overviewSources.compactMap { source -> Date? in
            guard
                let snap = snapshot.sources[source],
                snap.health.first(where: { $0.collector == .quota })?.status == .ok,
                let resetsAt = snap.quota?.resetsAt(for: .weekly),
                resetsAt > now
            else { return nil }
            return resetsAt
        }
        .min()
    }

    private var overviewHeader: some View {
        HStack(spacing: 4) {
            Text("来源")
                .frame(width: 28, alignment: .leading)
            header("近1h", width: 74)
            header("今日", width: 74)
            header("近24h", width: 74)
            header("周", width: 42)
            header("任务", width: 34)
        }
        .font(.system(size: 8, weight: .semibold))
        .foregroundStyle(IslandTheme.muted.opacity(0.66))
    }

    private func header(_ text: String, width: CGFloat) -> some View {
        Text(text)
            .frame(width: width, alignment: .center)
    }

    private func sourceRow(
        source: UsageSource,
        snapshot: SourceSnapshot?
    ) -> some View {
        let available = usageAvailable(snapshot)
        let statistics = snapshot?.usageStatistics ?? .empty
        let color = sourceColor(source)
        let weekly = quotaAvailable(snapshot)
            ? snapshot?.quota?.window(for: .weekly)?.usedPercent
            : nil

        return HStack(spacing: 4) {
            ZStack(alignment: .topTrailing) {
                SourceBadge(source: source)
                if (snapshot?.tasks.count ?? 0) > 0 {
                    Circle()
                        .fill(IslandTheme.healthy)
                        .frame(width: 5, height: 5)
                        .offset(x: 2, y: -2)
                }
            }
            .frame(width: 28, alignment: .leading)

            periodCell(
                metrics: statistics.lastHour,
                available: available,
                color: color
            )
            periodCell(
                metrics: statistics.today,
                available: available,
                color: color
            )
            periodCell(
                metrics: statistics.last24Hours,
                available: available,
                color: color
            )

            Text(weekly.map { String(format: "%.0f%%", $0) } ?? "—")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(color.opacity(0.9))
                .monospacedDigit()
                .frame(width: 42)

            Text(snapshot.map { "\($0.tasks.count)" } ?? "—")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(color.opacity(0.9))
                .monospacedDigit()
                .frame(width: 34)
        }
        .padding(.horizontal, 3)
        .padding(.vertical, 2)
        .background(
            color.opacity(0.055),
            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(color.opacity(0.13), lineWidth: 0.5)
        )
    }

    private func periodCell(
        metrics: UsageMetrics,
        available: Bool,
        color: Color
    ) -> some View {
        VStack(spacing: 0) {
            Text(available ? ResetFormatting.tokens(metrics.totalTokens) : "—")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(color)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            Text(
                available
                    ? "命中 \(ResetFormatting.hitRate(metrics.cacheHitRate))"
                    : "命中 —"
            )
            .font(.system(size: 7, weight: .semibold, design: .rounded))
            .foregroundStyle(color.opacity(0.68))
            .monospacedDigit()
            .lineLimit(1)
        }
        .frame(width: 74)
        .islandReadable()
    }

    private func usageAvailable(_ snapshot: SourceSnapshot?) -> Bool {
        guard let snapshot else { return false }
        return snapshot.health.first {
            $0.collector == .tokens
        }?.status != .error
    }

    private func quotaAvailable(_ snapshot: SourceSnapshot?) -> Bool {
        snapshot?.health.first { $0.collector == .quota }?.status == .ok
    }

    private func sourceColor(_ source: UsageSource) -> Color {
        switch source {
        case .codex: IslandTheme.goldBright
        case .opencode: IslandTheme.openCode
        case .grok: IslandTheme.grok
        }
    }
}

struct ExpandedIslandView: View {
    @ObservedObject var store: IslandStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            UsageOverviewView(store: store)

            UsageChartView(sources: store.snapshot.sources)
                .frame(height: 182)
                .clipped()

            ExpandedTasksView(snapshot: store.snapshot)
                .frame(height: 102)
        }
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

struct ExpandedTasksView: View {
    let snapshot: UnifiedSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text("正在执行")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(IslandTheme.muted)
                if !snapshot.allTasks.isEmpty {
                    Text("\(snapshot.allTasks.count)")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(IslandTheme.goldBright)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(IslandTheme.gold.opacity(0.2), in: Capsule())
                }
            }
            .islandReadable()

            if snapshot.allTasks.isEmpty {
                Text("暂无运行中的任务")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(IslandTheme.muted.opacity(0.6))
                    .islandReadable()
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .center)
            } else {
                ForEach(snapshot.visibleTasks(limit: 4)) { task in
                    taskRow(task)
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            IslandTheme.card.opacity(0.72),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(IslandTheme.gold.opacity(0.14), lineWidth: 0.6)
        )
    }

    private func taskRow(_ task: IslandTask) -> some View {
        let color = sourceColor(task.source)
        return HStack(spacing: 4) {
            Circle()
                .fill(IslandTheme.healthy)
                .frame(width: 5, height: 5)
            SourceBadge(source: task.source)
            Text(task.title.isEmpty ? String(task.id.prefix(8)) : task.title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(color)
                .lineLimit(1)
                .islandReadable()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(
            color.opacity(0.06),
            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(color.opacity(0.16), lineWidth: 0.5)
        )
    }

    private func sourceColor(_ source: UsageSource) -> Color {
        switch source {
        case .codex: IslandTheme.goldBright
        case .opencode: IslandTheme.openCode
        case .grok: IslandTheme.grok
        }
    }
}
