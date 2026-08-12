import SwiftUI
import CodexUsageCore

private extension View {
    func usageReadable() -> some View {
        shadow(color: .black.opacity(0.8), radius: 1.8, y: 0.7)
    }
}

struct CompactUsageView: View {
    @ObservedObject var store: UsageStore

    var body: some View {
        UsageOverviewView(store: store)
            .padding(5)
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
    @ObservedObject var store: UsageStore

    /// Shared first-column width so header「模型」and luna/sol badges stay fully visible.
    private let nameColumnWidth: CGFloat = 48
    /// Inset so the name column clears the card's left rounded clip (only this column shifts right).
    private let nameColumnLeading: CGFloat = 12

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

        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                overviewHeader
                if rows.isEmpty {
                    Text("未启用数据源")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(UsageTheme.muted.opacity(0.7))
                        .frame(maxWidth: .infinity, minHeight: 40, alignment: .center)
                        .usageReadable()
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
            .frame(maxWidth: .infinity, alignment: .topLeading)

            Rectangle()
                .fill(UsageTheme.gold.opacity(0.22))
                .frame(width: 1, height: dividerHeight)

            ZStack(alignment: .topTrailing) {
                PetView(state: pet)
                    .frame(width: 92, height: 92)
                if snapshot.runningCount > 0 {
                    Text("\(snapshot.runningCount)")
                        .font(.system(size: 11, weight: .black, design: .rounded))
                        .foregroundStyle(.black)
                        .frame(minWidth: 20, minHeight: 20)
                        .background(UsageTheme.goldBright, in: Circle())
                }
                // Close / restart / settings clustered at bottom-right of the pet panel.
                HStack(spacing: 4) {
                    usageControlButton(
                        systemName: "xmark",
                        help: "关闭应用",
                        foreground: Color(red: 1.0, green: 0.42, blue: 0.42)
                    ) {
                        store.quitApp()
                    }
                    usageControlButton(
                        systemName: "arrow.clockwise",
                        help: "重启应用",
                        foreground: UsageTheme.goldSoft.opacity(0.95)
                    ) {
                        store.restartApp()
                    }
                    settingsButton
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 1)
                .padding(.bottom, 1)
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 5)
        .padding(.bottom, 5)
        .frame(width: 512)
        .frame(minHeight: overviewMinHeight)
        .background(
            UsageTheme.card.opacity(0.72),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(UsageTheme.gold.opacity(0.15), lineWidth: 0.6)
        )
    }

    private func usageControlButton(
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
                .background(Color.black.opacity(0.55), in: Circle())
                .overlay(
                    Circle()
                        .stroke(UsageTheme.gold.opacity(0.28), lineWidth: 0.6)
                )
        }
        .buttonStyle(.plain)
        .help(help)
        // Keep panel expand/collapse from stealing the click.
        .contentShape(Circle())
    }

    private var settingsButton: some View {
        Button {
            store.openSettings()
        } label: {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(UsageTheme.goldSoft.opacity(0.92))
                .frame(width: 18, height: 18)
                .background(Color.black.opacity(0.45), in: Circle())
                .overlay(
                    Circle()
                        .stroke(UsageTheme.gold.opacity(0.28), lineWidth: 0.6)
                )
        }
        .buttonStyle(.plain)
        .help("设置")
        // Keep panel expand/collapse from stealing the click.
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
        let rowHeight: CGFloat = showsModelRows ? 44 : 32
        // Header ~18pt; no separate control row.
        return max(100, 28 + CGFloat(count) * rowHeight)
    }

    private var dividerHeight: CGFloat {
        let count = overviewRows.count
        let rowHeight: CGFloat = showsModelRows ? 44 : 32
        switch count {
        case 0, 1: return 92
        default: return min(220, 56 + CGFloat(count) * rowHeight)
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
                .frame(width: nameColumnWidth, alignment: .leading)
                .padding(.leading, nameColumnLeading)
            header("近1h", width: 80)
            header("今日", width: 80)
            header("近24h", width: 80)
            header(showsModelRows ? "占比/周" : "周重置", width: 56)
            header("任务", width: 32)
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(UsageTheme.muted.opacity(0.78))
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
                        .fill(UsageTheme.healthy)
                        .frame(width: 6, height: 6)
                        .offset(x: 2, y: -2)
                }
            }
            .frame(width: nameColumnWidth, alignment: .leading)
            .padding(.leading, nameColumnLeading)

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
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(color.opacity(0.9))
                .monospacedDigit()
                .frame(width: 32)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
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
                        .fill(UsageTheme.healthy)
                        .frame(width: 6, height: 6)
                        .offset(x: 2, y: -2)
                }
            }
            .frame(width: nameColumnWidth, alignment: .leading)
            .padding(.leading, nameColumnLeading)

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
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(color.opacity(taskCount == nil ? 0.35 : 0.9))
                .monospacedDigit()
                .frame(width: 32)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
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
        VStack(spacing: 1) {
            if showIO {
                // Model rows: input / output / cache hit — three lines.
                Text(available ? "入\(ResetFormatting.tokens(metrics.inputTokens))" : "入—")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(color)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(available ? "出\(ResetFormatting.tokens(metrics.outputTokens))" : "出—")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(color.opacity(0.82))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(
                    available
                        ? "命\(ResetFormatting.hitRate(metrics.cacheHitRate))"
                        : "命—"
                )
                .font(.system(size: 9, weight: .semibold, design: .rounded))
                .foregroundStyle(color.opacity(0.68))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            } else {
                Text(available ? ResetFormatting.tokens(metrics.totalTokens) : "—")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(color)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                Text(
                    available
                        ? "命中 \(ResetFormatting.hitRate(metrics.cacheHitRate))"
                        : "命中 —"
                )
                .font(.system(size: 9, weight: .semibold, design: .rounded))
                .foregroundStyle(color.opacity(0.72))
                .monospacedDigit()
                .lineLimit(1)
            }
        }
        .frame(width: 80)
        .usageReadable()
    }

    private func weekCell(
        percent: Double?,
        resetsAt: Date?,
        color: Color
    ) -> some View {
        VStack(spacing: 1) {
            Text(percent.map { String(format: "%.0f%%", $0) } ?? "—")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(color.opacity(0.95))
                .monospacedDigit()
                .lineLimit(1)
            Text(
                resetsAt.map { ResetFormatting.countdownCompact($0, now: store.now) } ?? "—"
            )
            .font(.system(size: 9, weight: .semibold, design: .rounded))
            .foregroundStyle(color.opacity(0.72))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
        .frame(width: 56)
        .usageReadable()
    }

    private func shareWeekCell(
        sharePercent: Double?,
        weeklyPercent: Double?,
        resetsAt: Date?,
        color: Color,
        showWeek: Bool
    ) -> some View {
        VStack(spacing: 1) {
            if showWeek, let weeklyPercent {
                // Primary model row: big = weekly quota used (overall), small = this model's share.
                Text(String(format: "%.0f%%", weeklyPercent))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(color.opacity(0.95))
                    .monospacedDigit()
                    .lineLimit(1)
                Text(sharePercent.map { "占\(String(format: "%.0f%%", $0))" } ?? "·")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(color.opacity(0.72))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } else {
                Text(sharePercent.map { String(format: "%.0f%%", $0) } ?? "—")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(color.opacity(0.95))
                    .monospacedDigit()
                    .lineLimit(1)
                if showWeek {
                    if let resetsAt {
                        Text(ResetFormatting.countdownCompact(resetsAt, now: store.now))
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundStyle(color.opacity(0.72))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    } else {
                        Text("周—")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundStyle(color.opacity(0.5))
                    }
                } else {
                    Text("·")
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .foregroundStyle(color.opacity(0.3))
                }
            }
        }
        .frame(width: 56)
        .usageReadable()
    }

    private func usageAvailable(_ snapshot: SourceSnapshot?) -> Bool {
        guard let snapshot else { return false }
        return snapshot.health.first {
            $0.collector == .tokens
        }?.status != .error
    }

    private func sourceColor(_ source: UsageSource) -> Color {
        switch source {
        case .codex: UsageTheme.goldBright
        case .opencode: UsageTheme.openCode
        case .grok: UsageTheme.grok
        }
    }

    private func modelColor(_ key: String, source: UsageSource) -> Color {
        switch key.lowercased() {
        case "sol": return UsageTheme.goldBright
        case "luna": return UsageTheme.violet
        case "terra": return UsageTheme.healthy
        default: return sourceColor(source).opacity(0.9)
        }
    }
}

struct ExpandedUsageView: View {
    @ObservedObject var store: UsageStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            UsageOverviewView(store: store)

            UsageChartView(sources: store.snapshot.sources)
                .frame(height: 210)
                .clipped()

            ExpandedTasksView(snapshot: store.snapshot)
                .frame(height: 110)
        }
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

struct ExpandedTasksView: View {
    let snapshot: UnifiedSnapshot

    private var runningTasks: [UsageTask] {
        snapshot.allTasks
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text("正在执行")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(UsageTheme.muted)
                if !runningTasks.isEmpty {
                    Text("\(runningTasks.count)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(UsageTheme.goldBright)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(UsageTheme.gold.opacity(0.2), in: Capsule())
                }
            }
            .usageReadable()

            if runningTasks.isEmpty {
                Text("暂无运行中的任务")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(UsageTheme.muted.opacity(0.6))
                    .usageReadable()
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .center)
            } else {
                let displayTasks = Array(runningTasks.prefix(4))
                ForEach(displayTasks) { task in
                    taskRow(task)
                }
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            UsageTheme.card.opacity(0.72),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(UsageTheme.gold.opacity(0.14), lineWidth: 0.6)
        )
    }

    private func taskRow(_ task: UsageTask) -> some View {
        let color = sourceColor(task.source)
        return HStack(spacing: 5) {
            Circle()
                .fill(UsageTheme.healthy)
                .frame(width: 6, height: 6)
            SourceBadge(source: task.source)
            Text(task.title.isEmpty ? String(task.id.prefix(8)) : task.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color)
                .lineLimit(1)
                .usageReadable()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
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
        case .codex: UsageTheme.goldBright
        case .opencode: UsageTheme.openCode
        case .grok: UsageTheme.grok
        }
    }
}
