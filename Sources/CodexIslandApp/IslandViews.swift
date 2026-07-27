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
        let weekly = snap.quota.window(for: .weekly)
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
                Text(resets.map { ResetFormatting.resetDateLabel($0) } ?? "重置 —")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(IslandTheme.goldSoft)
                    .lineLimit(1)
                    .islandReadable()
            }

            PetView(state: pet)
                .frame(width: 48, height: 48)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        // Hug content — do NOT expand to panel width (that caused the right empty gap).
    }
}

struct ExpandedIslandView: View {
    @ObservedObject var store: IslandStore

    var body: some View {
        let snap = store.snapshot
        let weekly = snap.quota.window(for: .weekly)
        let resets = weekly?.resetsAt
        let pet = PetResolver.resolve(running: snap.runningCount)

        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 5) {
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
                        .islandReadable()
                }

                PetView(state: pet)
                    .frame(width: 48, height: 48)

                Spacer(minLength: 0)
            }

            HStack(spacing: 3) {
                MetricCard(icon: "clock.fill", title: "进行中", value: "\(snap.runningCount)")
                MetricCard(icon: "envelope.fill", title: "未读", value: "0")
                MetricCard(icon: "square.stack.3d.up.fill", title: "Token", value: ResetFormatting.tokens(snap.rollingUsage.totalTokens))
                MetricCard(
                    icon: "creditcard.fill",
                    title: "费用",
                    value: ResetFormatting.usd(snap.rollingUsage.estimatedUSD, partial: snap.rollingUsage.costPartial)
                )
            }

            UsageChartView(points: snap.minuteUsage, summary: snap.hourSummary)

            VStack(alignment: .leading, spacing: 2) {
                Text("正在执行")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(IslandTheme.muted)
                    .islandReadable()
                if snap.tasks.isEmpty {
                    Text("暂无运行中的任务")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(IslandTheme.goldSoft)
                        .islandReadable()
                } else {
                    ForEach(snap.tasks.prefix(2)) { task in
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color.green.opacity(0.95))
                                .frame(width: 4, height: 4)
                            Text(task.title.isEmpty ? String(task.id.prefix(8)) : task.title)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(IslandTheme.goldBright)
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
