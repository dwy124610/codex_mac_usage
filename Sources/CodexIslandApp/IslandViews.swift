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
        let snap = store.snapshot
        let codex = snap.sources[.codex]
        let opencode = snap.sources[.opencode]
        let weekly = codex?.quota?.window(for: .weekly)
        let resets = weekly?.resetsAt
        let pet = PetResolver.resolve(running: snap.runningCount)

        HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 2) {
                Text("每周限额")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(IslandTheme.muted)
                    .islandReadable()
                Text(weekly.map { String(format: "%.1f%%", $0.usedPercent) } ?? "—")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(IslandTheme.goldBright)
                    .monospacedDigit()
                    .islandReadable()
                GoldProgressBar(percent: weekly?.usedPercent)
                    .frame(width: 58, height: 5)
            }

            Rectangle()
                .fill(IslandTheme.gold.opacity(0.4))
                .frame(width: 1, height: 42)

            VStack(alignment: .leading, spacing: 2) {
                Text(resets.map { ResetFormatting.verboseShort($0, now: store.now) } ?? "—")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(IslandTheme.goldBright)
                    .lineLimit(1)
                    .islandReadable()
                Text(
                    store.isCalibrating
                        ? "正在校准数据"
                        : (resets.map { ResetFormatting.resetDateLabel($0) } ?? "重置 —")
                )
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(IslandTheme.goldSoft)
                    .lineLimit(1)
                    .islandReadable()
            }

            if let oc = opencode {
                Rectangle()
                    .fill(IslandTheme.openCode.opacity(0.4))
                    .frame(width: 1, height: 42)

                VStack(alignment: .trailing, spacing: 1) {
                    Text("O")
                        .font(.system(size: 9, weight: .black, design: .rounded))
                        .foregroundStyle(IslandTheme.openCode)
                    Text(ResetFormatting.tokens(oc.hourSummary.totalTokens))
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(IslandTheme.openCode)
                        .monospacedDigit()
                        .lineLimit(1)
                    if oc.hourSummary.estimatedUSD > 0 {
                        Text(ResetFormatting.usd(oc.hourSummary.estimatedUSD, partial: oc.hourSummary.costPartial))
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(IslandTheme.openCode.opacity(0.8))
                    }
                }
                .islandReadable()
            }

            PetView(state: pet)
                .frame(width: 48, height: 48)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }
}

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

        VStack(alignment: .leading, spacing: 5) {
            if store.isCalibrating {
                Text("正在校准数据")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(IslandTheme.goldSoft)
                    .islandReadable()
            }

            HStack(alignment: .center, spacing: 5) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 3) {
                        SourceBadge(source: .codex)
                        Text("每周限额")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(IslandTheme.muted)
                    }
                    Text(weekly.map { String(format: "%.1f%%", $0.usedPercent) } ?? "—")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundStyle(IslandTheme.goldBright)
                        .monospacedDigit()
                        .islandReadable()
                    GoldProgressBar(percent: weekly?.usedPercent)
                        .frame(width: 58, height: 5)
                }

                Rectangle()
                    .fill(IslandTheme.gold.opacity(0.4))
                    .frame(width: 1, height: 44)

                VStack(alignment: .leading, spacing: 2) {
                    Text(resets.map { ResetFormatting.verboseShort($0, now: store.now) } ?? "—")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(IslandTheme.goldBright)
                        .lineLimit(1)
                        .islandReadable()
                    Text(resets.map { ResetFormatting.resetDateLabel($0) } ?? "重置 —")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(IslandTheme.goldSoft)
                        .lineLimit(1)
                        .islandReadable()
                }

                if let oc = opencode {
                    Rectangle()
                        .fill(IslandTheme.openCode.opacity(0.4))
                        .frame(width: 1, height: 44)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 3) {
                            SourceBadge(source: .opencode)
                            Text("近1小时")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(IslandTheme.muted)
                        }
                        Text(ResetFormatting.tokens(oc.hourSummary.totalTokens))
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .foregroundStyle(IslandTheme.openCode)
                            .monospacedDigit()
                            .islandReadable()
                        Text(ResetFormatting.usd(oc.hourSummary.estimatedUSD, partial: oc.hourSummary.costPartial))
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(IslandTheme.openCode.opacity(0.8))
                            .islandReadable()
                    }
                }

                PetView(state: pet)
                    .frame(width: 48, height: 48)

                Spacer(minLength: 0)
            }

            HStack(spacing: 3) {
                UnifiedMetricCard(
                    title: "进行中",
                    value: "\(snap.runningCount)",
                    subtitle: sourceCount > 1 ? snap.sources.map { "\($0.key.shortLabel) \($0.value.tasks.count)" }.joined(separator: " · ") : nil
                )
                UnifiedMetricCard(
                    title: "Token 24h",
                    value: ResetFormatting.tokens(snap.combinedUsage.totalTokens),
                    subtitle: sourceCount > 1 ? snap.sources.map { "\($0.key.shortLabel) \(ResetFormatting.tokens($0.value.rollingUsage.totalTokens))" }.joined(separator: " · ") : nil
                )
                UnifiedMetricCard(
                    title: "费用 24h",
                    value: ResetFormatting.usd(snap.combinedUsage.estimatedUSD, partial: snap.combinedUsage.costPartial),
                    subtitle: sourceCount > 1 ? snap.sources.map { "\($0.key.shortLabel) \(ResetFormatting.usd($0.value.rollingUsage.estimatedUSD, partial: $0.value.rollingUsage.costPartial))" }.joined(separator: " · ") : nil
                )
                UnifiedMetricCard(
                    title: "数据源",
                    value: "\(sourceCount)/2",
                    subtitle: allHealthy ? "正常" : "异常"
                )
            }

            UsageChartView(points: snap.combinedMinuteUsage, summary: codex?.hourSummary ?? .empty)

            VStack(alignment: .leading, spacing: 2) {
                Text("正在执行")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(IslandTheme.muted)
                    .islandReadable()
                if snap.allTasks.isEmpty {
                    Text("暂无运行中的任务")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(IslandTheme.goldSoft)
                        .islandReadable()
                } else {
                    ForEach(snap.allTasks.prefix(3)) { task in
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color.green.opacity(0.95))
                                .frame(width: 4, height: 4)
                            SourceBadge(source: task.source)
                            Text(titleOrID(task))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(sourceColor(task.source))
                                .lineLimit(1)
                                .islandReadable()
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(IslandTheme.card, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func titleOrID(_ task: IslandTask) -> String {
        task.title.isEmpty ? String(task.id.prefix(8)) : task.title
    }

    private func sourceColor(_ source: UsageSource) -> Color {
        switch source {
        case .codex: IslandTheme.goldBright
        case .opencode: IslandTheme.openCode
        }
    }
}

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

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 7, weight: .semibold))
                .foregroundStyle(IslandTheme.muted)
            Text(value)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(IslandTheme.goldBright)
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
                .stroke(IslandTheme.gold.opacity(0.16), lineWidth: 0.6)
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
