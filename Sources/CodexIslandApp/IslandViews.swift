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

/// One overview table row: whole source, or a Codex model split.
private enum OverviewRowItem: Identifiable {
    case source(UsageSource)
    case model(source: UsageSource, breakdown: ModelUsageBreakdown, isFirst: Bool)

    var id: String {
        switch self {
        case .source(let source):
            return "source-\(source.rawValue)"
        case .model(let source, let breakdown, _):
            return "model-\(source.rawValue)-\(breakdown.modelKey)"
        }
    }
}

/// The stable overview shared verbatim by compact and expanded states.
struct UsageOverviewView: View {
    @ObservedObject var store: IslandStore

    var body: some View {
        let snapshot = store.snapshot
        let sources = overviewSources
        let rows = overviewRows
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
                if rows.isEmpty {
                    Text("未启用数据源")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(IslandTheme.muted.opacity(0.7))
                        .frame(maxWidth: .infinity, minHeight: 36, alignment: .center)
                        .islandReadable()
                } else {
                    ForEach(rows) { row in
                        switch row {
                        case .source(let source):
                            sourceRow(
                                source: source,
                                snapshot: snapshot.sources[source]
                            )
                        case .model(let source, let breakdown, let isFirst):
                            modelRow(
                                source: source,
                                breakdown: breakdown,
                                snapshot: snapshot.sources[source],
                                isFirst: isFirst
                            )
                        }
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

    /// Source rows, with Codex expanded into model rows when breakdown is available.
    private var overviewRows: [OverviewRowItem] {
        var rows: [OverviewRowItem] = []
        for source in overviewSources {
            let snapshot = store.snapshot.sources[source]
            if source == .codex,
               let models = snapshot?.modelBreakdowns,
               !models.isEmpty {
                for (index, model) in models.enumerated() {
                    rows.append(.model(source: source, breakdown: model, isFirst: index == 0))
                }
            } else {
                rows.append(.source(source))
            }
        }
        return rows
    }

    private var overviewMinHeight: CGFloat {
        let count = max(1, overviewRows.count)
        // Model rows are taller (入/出/命中 three lines).
        let rowHeight: CGFloat = showsModelRows ? 36 : 28
        // +22 for top-left close/restart control row
        return max(112, 62 + CGFloat(count) * rowHeight)
    }

    private var dividerHeight: CGFloat {
        let count = overviewRows.count
        let rowHeight: CGFloat = showsModelRows ? 36 : 28
        switch count {
        case 0, 1: return 90
        default: return min(200, 70 + CGFloat(count) * rowHeight)
        }
    }

    private var showsModelRows: Bool {
        overviewRows.contains {
            if case .model = $0 { return true }
            return false
        }
    }

    private var overviewHeader: some View {
        HStack(spacing: 4) {
            Text(showsModelRows ? "模型" : "来源")
                .frame(width: 36, alignment: .leading)
            header("近1h", width: 72)
            header("今日", width: 72)
            header("近24h", width: 72)
            header(showsModelRows ? "占比/周" : "周重置", width: 52)
            header("任务", width: 28)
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
        let weeklyWindow = snapshot?.quota?.window(for: .weekly)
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
            .frame(width: 36, alignment: .leading)

            periodCell(
                metrics: statistics.lastHour,
                available: available,
                color: color,
                showIO: false
            )
            periodCell(
                metrics: statistics.today,
                available: available,
                color: color,
                showIO: false
            )
            periodCell(
                metrics: statistics.last24Hours,
                available: available,
                color: color,
                showIO: false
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
                .frame(width: 28)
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

    private func modelRow(
        source: UsageSource,
        breakdown: ModelUsageBreakdown,
        snapshot: SourceSnapshot?,
        isFirst: Bool
    ) -> some View {
        let available = usageAvailable(snapshot)
        let color = modelColor(breakdown.modelKey, source: source)
        let todayTotal = snapshot?.usageStatistics.today.totalTokens ?? 0
        let share = breakdown.today.sharePercent(of: todayTotal)
            ?? breakdown.last24Hours.sharePercent(
                of: snapshot?.usageStatistics.last24Hours.totalTokens ?? 0
            )
        let weeklyWindow = isFirst ? snapshot?.quota?.window(for: .weekly) : nil
        let weeklyPercent = weeklyWindow?.usedPercent
        let weeklyReset = weeklyWindow?.resetsAt.flatMap { $0 > store.now ? $0 : nil }
        let taskCount = isFirst ? (snapshot?.tasks.count ?? 0) : nil

        // Green pulse on models with recent 1h usage (running / active).
        let recentlyActive = available && breakdown.lastHour.totalTokens > 0

        return HStack(spacing: 4) {
            ZStack(alignment: .topTrailing) {
                ModelBadge(modelKey: breakdown.modelKey, source: source)
                if recentlyActive {
                    Circle()
                        .fill(IslandTheme.healthy)
                        .frame(width: 5, height: 5)
                        .offset(x: 2, y: -2)
                }
            }
            .frame(width: 36, alignment: .leading)

            periodCell(
                metrics: breakdown.lastHour,
                available: available,
                color: color,
                showIO: true
            )
            periodCell(
                metrics: breakdown.today,
                available: available,
                color: color,
                showIO: true
            )
            periodCell(
                metrics: breakdown.last24Hours,
                available: available,
                color: color,
                showIO: true
            )

            shareWeekCell(
                sharePercent: share,
                weeklyPercent: weeklyPercent,
                resetsAt: weeklyReset,
                color: color,
                showWeek: isFirst
            )

            Text(taskCount.map { "\($0)" } ?? "·")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(color.opacity(taskCount == nil ? 0.35 : 0.9))
                .monospacedDigit()
                .frame(width: 28)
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
        color: Color,
        showIO: Bool
    ) -> some View {
        VStack(spacing: 0) {
            if showIO {
                // Model rows: input / output / cache hit — three lines.
                Text(available ? "入\(ResetFormatting.tokens(metrics.inputTokens))" : "入—")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(color)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Text(available ? "出\(ResetFormatting.tokens(metrics.outputTokens))" : "出—")
                    .font(.system(size: 8, weight: .semibold, design: .rounded))
                    .foregroundStyle(color.opacity(0.78))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Text(
                    available
                        ? "命\(ResetFormatting.hitRate(metrics.cacheHitRate))"
                        : "命—"
                )
                .font(.system(size: 7, weight: .semibold, design: .rounded))
                .foregroundStyle(color.opacity(0.62))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            } else {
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
        }
        .frame(width: 72)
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
        .frame(width: 52)
        .islandReadable()
    }

    private func shareWeekCell(
        sharePercent: Double?,
        weeklyPercent: Double?,
        resetsAt: Date?,
        color: Color,
        showWeek: Bool
    ) -> some View {
        VStack(spacing: 0) {
            Text(sharePercent.map { String(format: "%.0f%%", $0) } ?? "—")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(color.opacity(0.95))
                .monospacedDigit()
                .lineLimit(1)
            if showWeek {
                if let weeklyPercent {
                    Text("周\(String(format: "%.0f%%", weeklyPercent))")
                        .font(.system(size: 7, weight: .semibold, design: .rounded))
                        .foregroundStyle(color.opacity(0.68))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                } else if let resetsAt {
                    Text(ResetFormatting.countdownCompact(resetsAt, now: store.now))
                        .font(.system(size: 7, weight: .semibold, design: .rounded))
                        .foregroundStyle(color.opacity(0.68))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                } else {
                    Text("周—")
                        .font(.system(size: 7, weight: .semibold, design: .rounded))
                        .foregroundStyle(color.opacity(0.5))
                }
            } else {
                Text("·")
                    .font(.system(size: 7, weight: .semibold, design: .rounded))
                    .foregroundStyle(color.opacity(0.3))
            }
        }
        .frame(width: 52)
        .islandReadable()
    }

    private func usageAvailable(_ snapshot: SourceSnapshot?) -> Bool {
        guard let snapshot else { return false }
        return snapshot.health.first {
            $0.collector == .tokens
        }?.status != .error
    }

    private func sourceColor(_ source: UsageSource) -> Color {
        switch source {
        case .codex: IslandTheme.goldBright
        case .opencode: IslandTheme.openCode
        case .grok: IslandTheme.grok
        }
    }

    private func modelColor(_ key: String, source: UsageSource) -> Color {
        switch key.lowercased() {
        case "sol": return IslandTheme.goldBright
        case "luna": return IslandTheme.violet
        case "terra": return IslandTheme.healthy
        default: return sourceColor(source).opacity(0.9)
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
