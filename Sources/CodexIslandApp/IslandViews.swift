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

        HStack(spacing: 8) {
            VStack(spacing: 3) {
                HStack(spacing: 4) {
                    windowControlButtons
                    Spacer(minLength: 0)
                }
                overviewHeader
                if sources.isEmpty {
                    Text("未启用数据源")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(IslandTheme.muted.opacity(0.7))
                        .frame(maxWidth: .infinity, minHeight: 36, alignment: .center)
                        .islandReadable()
                } else {
                    ForEach(sources, id: \.self) { source in
                        sourceRow(
                            source: source,
                            snapshot: snapshot.sources[source]
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity)

            Rectangle()
                .fill(IslandTheme.gold.opacity(0.22))
                .frame(width: 1, height: dividerHeight)

            ZStack(alignment: .topTrailing) {
                PetView(state: pet)
                    .frame(width: 90, height: 90)
                if snapshot.runningCount > 0 {
                    Text("\(snapshot.runningCount)")
                        .font(.system(size: 9, weight: .black, design: .rounded))
                        .foregroundStyle(.black)
                        .frame(minWidth: 18, minHeight: 18)
                        .background(IslandTheme.goldBright, in: Circle())
                }
                settingsButton
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 2)
                    .padding(.bottom, 2)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .frame(width: 468)
        .frame(minHeight: overviewMinHeight)
        .background(
            IslandTheme.card.opacity(0.72),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(IslandTheme.gold.opacity(0.15), lineWidth: 0.6)
        )
    }

    private var windowControlButtons: some View {
        HStack(spacing: 4) {
            islandControlButton(
                systemName: "xmark",
                help: "关闭应用",
                foreground: Color(red: 1.0, green: 0.42, blue: 0.42)
            ) {
                store.quitApp()
            }
            islandControlButton(
                systemName: "arrow.clockwise",
                help: "重启应用",
                foreground: IslandTheme.goldSoft.opacity(0.95)
            ) {
                store.restartApp()
            }
        }
    }

    private func islandControlButton(
        systemName: String,
        help: String,
        foreground: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(foreground)
                .frame(width: 18, height: 18)
                .background(Color.black.opacity(0.5), in: Circle())
                .overlay(
                    Circle()
                        .stroke(IslandTheme.gold.opacity(0.28), lineWidth: 0.6)
                )
        }
        .buttonStyle(.plain)
        .help(help)
        // Keep island expand/collapse from stealing the click.
        .contentShape(Circle())
    }

    private var settingsButton: some View {
        Button {
            store.openSettings()
        } label: {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(IslandTheme.goldSoft.opacity(0.92))
                .frame(width: 22, height: 22)
                .background(Color.black.opacity(0.45), in: Circle())
                .overlay(
                    Circle()
                        .stroke(IslandTheme.gold.opacity(0.28), lineWidth: 0.6)
                )
        }
        .buttonStyle(.plain)
        .help("设置")
        // Keep island expand/collapse from stealing the click.
        .contentShape(Circle())
    }

    private var overviewSources: [UsageSource] {
        store.enabledSources
    }

    private var overviewMinHeight: CGFloat {
        let count = max(1, overviewSources.count)
        // +22 for top-left close/restart control row
        return max(112, 62 + CGFloat(count) * 26)
    }

    private var dividerHeight: CGFloat {
        switch overviewSources.count {
        case 0, 1: 90
        case 2: 114
        default: 136
        }
    }

    private var overviewHeader: some View {
        HStack(spacing: 4) {
            Text("来源")
                .frame(width: 28, alignment: .leading)
            header("近1h", width: 68)
            header("今日", width: 68)
            header("近24h", width: 68)
            header("周重置", width: 64)
            header("任务", width: 30)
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
        let quotaOK = quotaAvailable(snapshot)
        let weeklyWindow = quotaOK ? snapshot?.quota?.window(for: .weekly) : nil
        let weeklyPercent = weeklyWindow?.usedPercent
        let weeklyReset = weeklyWindow?.resetsAt.flatMap { $0 > store.now ? $0 : nil }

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

            weekCell(
                percent: weeklyPercent,
                resetsAt: weeklyReset,
                color: color
            )

            Text(snapshot.map { "\($0.tasks.count)" } ?? "—")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(color.opacity(0.9))
                .monospacedDigit()
                .frame(width: 30)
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
        .frame(width: 68)
        .islandReadable()
    }

    private func weekCell(
        percent: Double?,
        resetsAt: Date?,
        color: Color
    ) -> some View {
        VStack(spacing: 0) {
            Text(percent.map { String(format: "%.0f%%", $0) } ?? "—")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(color.opacity(0.95))
                .monospacedDigit()
                .lineLimit(1)
            Text(
                resetsAt.map { ResetFormatting.countdownCompact($0, now: store.now) } ?? "—"
            )
            .font(.system(size: 7, weight: .semibold, design: .rounded))
            .foregroundStyle(color.opacity(0.68))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
        .frame(width: 64)
        .islandReadable()
    }

    private func usageAvailable(_ snapshot: SourceSnapshot?) -> Bool {
        guard let snapshot else { return false }
        return snapshot.health.first {
            $0.collector == .tokens
        }?.status != .error
    }

    private func quotaAvailable(_ snapshot: SourceSnapshot?) -> Bool {
        true  // always show last known quota (via retainingSuccessfulData on stale)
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
                .frame(height: 210)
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

    private var runningTasks: [IslandTask] {
        snapshot.allTasks
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text("正在执行")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(IslandTheme.muted)
                if !runningTasks.isEmpty {
                    Text("\(runningTasks.count)")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(IslandTheme.goldBright)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(IslandTheme.gold.opacity(0.2), in: Capsule())
                }
            }
            .islandReadable()

            if runningTasks.isEmpty {
                Text("暂无运行中的任务")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(IslandTheme.muted.opacity(0.6))
                    .islandReadable()
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .center)
            } else {
                let displayTasks = Array(runningTasks.prefix(4))
                ForEach(displayTasks) { task in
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
