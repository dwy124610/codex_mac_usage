import SwiftUI
import CodexIslandCore

private extension View {
    func islandReadable() -> some View {
        shadow(color: .black.opacity(0.8), radius: 1.8, y: 0.7)
    }
}

// MARK: - Compact

struct CompactIslandView: View {
    @ObservedObject var store: IslandStore

    var body: some View {
        let snap = store.snapshot
        let codex = snap.sources[.codex]
        let opencode = snap.sources[.opencode]
        let pet = PetResolver.resolve(running: snap.runningCount)

        HStack(spacing: 0) {
            compactSourceSection(source: .codex, snapshot: codex)
            if store.openCodeEnabled {
                separator(IslandTheme.openCode)
                compactSourceSection(source: .opencode, snapshot: opencode)
            }
            separator(IslandTheme.gold)
            PetView(state: pet)
                .frame(width: 44, height: 44)
                .padding(.leading, 4)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
    }

    private func compactSourceSection(source: UsageSource, snapshot: SourceSnapshot?) -> some View {
        let color = sourceColor(source)
        let tokenHealth = snapshot?.health.first { $0.collector == .tokens }
        let quotaHealth = snapshot?.health.first { $0.collector == .quota }
        let hasUsageData = snapshot != nil && tokenHealth?.status != .error
        let hasQuotaData = quotaHealth?.status == .ok
        let summary = hasUsageData ? snapshot?.hourSummary : nil
        let weekly = hasQuotaData ? snapshot?.quota?.window(for: .weekly) : nil
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 3) {
                        SourceBadge(source: source)
                        Text("近1h")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(color.opacity(0.8))
                    }
                    Text(summary.map { ResetFormatting.tokens($0.totalTokens) } ?? "—")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(color)
                        .monospacedDigit()
                        .islandReadable()
                }
                .padding(.trailing, 2)

                VStack(alignment: .leading, spacing: 1) {
                    Text(summary.map { ResetFormatting.usd($0.estimatedUSD, partial: $0.costPartial) } ?? "—")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(color)
                        .lineLimit(1)
                        .islandReadable()
                    Text(hasUsageData ? "\(snapshot?.tasks.count ?? 0) 进行中" : "— 进行中")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(color.opacity(0.7))
                        .lineLimit(1)
                        .islandReadable()
                }
            }

            HStack(spacing: 4) {
                Text(weekly.map { String(format: "周 %.1f%%", $0.usedPercent) } ?? "周 —")
                Text("·")
                    .foregroundStyle(color.opacity(0.4))
                Text(weekly?.resetsAt.map(ResetFormatting.resetDateLabel) ?? "重置 —")
            }
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(color.opacity(0.82))
            .monospacedDigit()
            .lineLimit(1)
            .islandReadable()
        }
    }

    private func sourceColor(_ source: UsageSource) -> Color {
        switch source {
        case .codex: IslandTheme.goldBright
        case .opencode: IslandTheme.openCode
        }
    }

    private func separator(_ color: Color) -> some View {
        Rectangle()
            .fill(color.opacity(0.35))
            .frame(width: 1, height: 48)
            .padding(.horizontal, 3)
    }
}

// MARK: - Expanded

struct ExpandedIslandView: View {
    @ObservedObject var store: IslandStore

    var body: some View {
        let snap = store.snapshot
        let codex = snap.sources[.codex]
        let opencode = snap.sources[.opencode]
        let weekly = codex?.quota?.window(for: .weekly)
        let resets = weekly?.resetsAt
        let pet = PetResolver.resolve(running: snap.runningCount)
        let sourceCount = snap.sources.count
        let allHealthy = snap.sources.values.allSatisfy { src in
            src.health.allSatisfy { $0.status == .ok }
        }

        VStack(alignment: .leading, spacing: 4) {
            if store.isCalibrating {
                calibrationBanner
            }

            topRow(weekly: weekly, resets: resets, opencode: opencode, pet: pet)

            metricsRow(sourceCount: sourceCount, allHealthy: allHealthy, snap: snap)

            UsageChartView(
                series: snap.chartSeries,
                combinedSummary: snap.combinedHourSummary
            )
            .frame(height: 110)
            .clipped()

            tasksSection(snap: snap)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var calibrationBanner: some View {
        Text("正在校准数据…")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(IslandTheme.goldSoft)
            .islandReadable()
    }

    private func topRow(weekly: QuotaWindow?, resets: Date?, opencode: SourceSnapshot?, pet: PetState) -> some View {
        HStack(alignment: .center, spacing: 4) {
            codexBlock(weekly: weekly, resets: resets)

            if let oc = opencode, oc.hourSummary.totalTokens > 0 || oc.rollingUsage.totalTokens > 0 {
                openCodeBlock(oc: oc)
            }

            Spacer(minLength: 0)
            PetView(state: pet)
                .frame(width: 40, height: 40)
        }
    }

    private func codexBlock(weekly: QuotaWindow?, resets: Date?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 3) {
                SourceBadge(source: .codex)
                Text("每周限额")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(IslandTheme.goldSoft)
            }
            Text(weekly.map { String(format: "%.1f%%", $0.usedPercent) } ?? "—")
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(IslandTheme.goldBright)
                .monospacedDigit()
                .islandReadable()
            GoldProgressBar(percent: weekly?.usedPercent)
                .frame(width: 62, height: 5)
            Text(resets.map { "重置 \(ResetFormatting.resetDateLabel($0))" } ?? "—")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(IslandTheme.goldSoft)
                .islandReadable()
        }
        .padding(.trailing, 6)
    }

    private func openCodeBlock(oc: SourceSnapshot) -> some View {
        HStack(spacing: 4) {
            Rectangle()
                .fill(IslandTheme.openCode)
                .frame(width: 2.5, height: 50)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 3) {
                    SourceBadge(source: .opencode)
                    Text("近1小时")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(IslandTheme.openCode.opacity(0.8))
                }
                Text(ResetFormatting.tokens(oc.hourSummary.totalTokens))
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(IslandTheme.openCode)
                    .monospacedDigit()
                    .islandReadable()
                Text(ResetFormatting.usd(oc.hourSummary.estimatedUSD, partial: oc.hourSummary.costPartial))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(IslandTheme.openCode.opacity(0.85))
                    .islandReadable()
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(IslandTheme.openCode.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(IslandTheme.openCode.opacity(0.25), lineWidth: 0.6)
        )
    }

    private func metricsRow(sourceCount: Int, allHealthy: Bool, snap: UnifiedSnapshot) -> some View {
        let codex = snap.sources[.codex]
        let opencode = snap.sources[.opencode]
        return HStack(spacing: 3) {
            UnifiedMetricCard(
                title: "进行中",
                value: "\(snap.runningCount)",
                subtitle: "C \(codex?.tasks.count ?? 0) · O \(opencode?.tasks.count ?? 0)"
            )
            UnifiedMetricCard(
                title: "近24h Token",
                value: ResetFormatting.tokens(snap.combinedUsage.totalTokens),
                subtitle: sourceCount > 1
                    ? "C \(ResetFormatting.tokens(codex?.rollingUsage.totalTokens ?? 0)) · O \(ResetFormatting.tokens(opencode?.rollingUsage.totalTokens ?? 0))"
                    : nil
            )
            UnifiedMetricCard(
                title: "近24h 费用",
                value: ResetFormatting.usd(snap.combinedUsage.estimatedUSD, partial: snap.combinedUsage.costPartial),
                subtitle: sourceCount > 1
                    ? "C \(ResetFormatting.usd(codex?.rollingUsage.estimatedUSD ?? 0, partial: codex?.rollingUsage.costPartial ?? false)) · O \(ResetFormatting.usd(opencode?.rollingUsage.estimatedUSD ?? 0, partial: opencode?.rollingUsage.costPartial ?? false))"
                    : nil
            )
            UnifiedMetricCard(
                title: "数据源",
                value: "\(sourceCount)/2",
                subtitle: allHealthy ? "正常" : "异常",
                accentColor: allHealthy ? IslandTheme.healthy : IslandTheme.error
            )
        }
    }

    private func tasksSection(snap: UnifiedSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text("正在执行")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(IslandTheme.muted)
                if snap.allTasks.count > 0 {
                    Text("\(snap.allTasks.count)")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(IslandTheme.goldBright)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(IslandTheme.gold.opacity(0.2), in: Capsule())
                }
            }
            .islandReadable()

            if snap.allTasks.isEmpty {
                Text("暂无运行中的任务")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(IslandTheme.muted.opacity(0.6))
                    .islandReadable()
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 4)
            } else {
                ForEach(snap.visibleTasks(limit: 4)) { task in
                    taskRow(task)
                }
            }
        }
    }

    private func taskRow(_ task: IslandTask) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(Color.green.opacity(0.95))
                .frame(width: 5, height: 5)
            SourceBadge(source: task.source)
            Text(task.title.isEmpty ? String(task.id.prefix(8)) : task.title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(sourceColor(task.source))
                .lineLimit(1)
                .islandReadable()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(taskBg(task.source), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(taskBorder(task.source), lineWidth: 0.5)
        )
    }

    private func sourceColor(_ source: UsageSource) -> Color {
        switch source {
        case .codex: IslandTheme.goldBright
        case .opencode: IslandTheme.openCode
        }
    }

    private func taskBg(_ source: UsageSource) -> Color {
        switch source {
        case .codex: IslandTheme.card
        case .opencode: IslandTheme.openCode.opacity(0.08)
        }
    }

    private func taskBorder(_ source: UsageSource) -> Color {
        switch source {
        case .codex: IslandTheme.gold.opacity(0.12)
        case .opencode: IslandTheme.openCode.opacity(0.2)
        }
    }
}

// MARK: - Cards

struct MetricCard: View {
    let icon: String
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 2) {
                Image(systemName: icon)
                    .font(.system(size: 7, weight: .semibold))
                    .foregroundStyle(IslandTheme.violet)
                Text(title)
                    .font(.system(size: 7, weight: .semibold))
                    .foregroundStyle(IslandTheme.muted)
            }
            Text(value)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(IslandTheme.goldBright)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .islandReadable()
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(IslandTheme.card, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(IslandTheme.gold.opacity(0.16), lineWidth: 0.6)
        )
    }
}

struct UnifiedMetricCard: View {
    let title: String
    let value: String
    var subtitle: String?
    var accentColor: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 7, weight: .semibold))
                .foregroundStyle(IslandTheme.muted)
            Text(value)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(accentColor ?? IslandTheme.goldBright)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .islandReadable()
            if let sub = subtitle {
                Text(sub)
                    .font(.system(size: 7, weight: .medium))
                    .foregroundStyle(IslandTheme.muted.opacity(0.7))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(IslandTheme.card, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke((accentColor ?? IslandTheme.gold).opacity(0.16), lineWidth: 0.6)
        )
    }
}

struct GoldProgressBar: View {
    let percent: Double?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().stroke(IslandTheme.gold.opacity(0.4), lineWidth: 0.7)
                    .background(Capsule().fill(IslandTheme.track.opacity(0.45)))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [IslandTheme.gold, IslandTheme.goldBright],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(3, geo.size.width * CGFloat((percent ?? 0) / 100)))
            }
        }
    }
}
