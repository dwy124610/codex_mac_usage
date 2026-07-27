import Charts
import SwiftUI
import CodexIslandCore

enum ChartFilter: String, CaseIterable {
    case all
    case codex
    case opencode

    var label: String {
        switch self {
        case .all: "全部"
        case .codex: "Codex"
        case .opencode: "OpenCode"
        }
    }

    var source: UsageSource? {
        switch self {
        case .all: nil
        case .codex: .codex
        case .opencode: .opencode
        }
    }
}

struct UsageChartView: View {
    let series: [UsageChartSeries]
    let combinedSummary: HourUsageSummary
    @State private var sourceFilter: ChartFilter = .all

    private var availableFilters: [ChartFilter] {
        [.all] + series.map { item in
            item.source == .codex ? .codex : .opencode
        }
    }

    private var activeSeries: [UsageChartSeries] {
        guard let source = sourceFilter.source else { return series }
        return series.filter { $0.source == source }
    }

    private var activeSummary: HourUsageSummary {
        guard let source = sourceFilter.source else { return combinedSummary }
        return series.first(where: { $0.source == source })?.summary ?? .empty
    }

    private var allPoints: [MinuteUsagePoint] {
        activeSeries.flatMap(\.points)
    }

    private var labels: [ChartLabel] {
        guard sourceFilter != .all else { return [] }
        return Self.pickLabels(in: allPoints)
    }

    private var yMax: Double {
        let peak = allPoints.map(\.totalTokens).max() ?? 0
        return max(1, Double(peak) * 1.5)
    }

    private var annotationColor: Color {
        guard let source = sourceFilter.source else { return IslandTheme.goldBright }
        return color(for: source)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text(activeSummary.caption)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(sourceFilter == .opencode ? IslandTheme.openCode : IslandTheme.goldBright)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .shadow(color: .black.opacity(0.7), radius: 1.2, y: 0.5)

                if sourceFilter == .all {
                    sourceLegend
                }

                Spacer(minLength: 0)

                Picker("来源", selection: $sourceFilter) {
                    ForEach(availableFilters, id: \.self) { filter in
                        Text(filter.label).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
                .scaleEffect(0.75)
            }

            if allPoints.allSatisfy({ $0.totalTokens == 0 }) {
                Text("暂无分钟级曲线")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(IslandTheme.muted.opacity(0.7))
                    .frame(maxWidth: .infinity, minHeight: 68, alignment: .center)
            } else {
                Chart {
                    ForEach(activeSeries) { item in
                        ForEach(item.points) { point in
                            LineMark(
                                x: .value("分钟", point.minuteStart),
                                y: .value("Token", point.totalTokens),
                                series: .value("来源", item.source.rawValue)
                            )
                            .foregroundStyle(color(for: item.source))
                            .interpolationMethod(.catmullRom)
                            .lineStyle(StrokeStyle(lineWidth: 1.5))

                            AreaMark(
                                x: .value("分钟", point.minuteStart),
                                y: .value("Token", point.totalTokens),
                                series: .value("来源", item.source.rawValue)
                            )
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [
                                        color(for: item.source).opacity(sourceFilter == .all ? 0.10 : 0.22),
                                        .clear,
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .interpolationMethod(.catmullRom)
                        }
                    }

                    ForEach(labels) { item in
                        PointMark(
                            x: .value("分钟", item.point.minuteStart),
                            y: .value("Token", item.point.totalTokens)
                        )
                        .symbolSize(18)
                        .foregroundStyle(annotationColor)
                        .annotation(position: item.position, spacing: 2) {
                            VStack(spacing: 0) {
                                Text(ResetFormatting.tokens(item.point.totalTokens))
                                    .font(.system(size: 7, weight: .bold, design: .rounded))
                                    .foregroundStyle(Color.white)
                                if item.point.estimatedUSD > 0 {
                                    Text(ResetFormatting.usd(item.point.estimatedUSD, partial: item.point.costPartial))
                                        .font(.system(size: 6, weight: .semibold, design: .rounded))
                                        .foregroundStyle(annotationColor.opacity(0.8))
                                }
                            }
                            .padding(.horizontal, 3)
                            .padding(.vertical, 1)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(Color.black.opacity(0.75))
                            )
                        }
                    }
                }
                .chartYScale(domain: 0 ... yMax)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.35))
                            .foregroundStyle(IslandTheme.gold.opacity(0.10))
                        AxisValueLabel(anchor: .top) {
                            if let date = value.as(Date.self) {
                                Text(Self.timeLabel(date))
                                    .font(.system(size: 7, weight: .semibold))
                                    .foregroundStyle(IslandTheme.muted)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 2)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.35))
                            .foregroundStyle(IslandTheme.gold.opacity(0.10))
                        AxisValueLabel {
                            if let n = value.as(Double.self) {
                                Text(ResetFormatting.tokens(Int64(n)))
                                    .font(.system(size: 7, weight: .semibold, design: .rounded))
                                    .foregroundStyle(IslandTheme.muted.opacity(0.85))
                            }
                        }
                    }
                }
                .chartLegend(.hidden)
                .frame(height: 68)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(IslandTheme.card.opacity(0.9), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(IslandTheme.gold.opacity(0.14), lineWidth: 0.6)
        )
        .clipped()
        .onChange(of: availableFilters) { _, filters in
            if !filters.contains(sourceFilter) {
                sourceFilter = .all
            }
        }
    }

    private var sourceLegend: some View {
        HStack(spacing: 4) {
            ForEach(series) { item in
                HStack(spacing: 2) {
                    Circle()
                        .fill(color(for: item.source))
                        .frame(width: 4, height: 4)
                    Text(item.source == .codex ? "C" : "O")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(color(for: item.source))
                }
            }
        }
    }

    private func color(for source: UsageSource) -> Color {
        switch source {
        case .codex: IslandTheme.goldBright
        case .opencode: IslandTheme.openCode
        }
    }

    struct ChartLabel: Identifiable {
        var id: Date { point.minuteStart }
        var point: MinuteUsagePoint
        var position: AnnotationPosition
    }

    static func pickLabels(in points: [MinuteUsagePoint]) -> [ChartLabel] {
        let active = points.filter { $0.totalTokens > 0 }
        guard !active.isEmpty else { return [] }
        let minGap: TimeInterval = 12 * 60
        let ranked = active.sorted { $0.totalTokens > $1.totalTokens }
        var chosen: [MinuteUsagePoint] = []
        for candidate in ranked {
            let farEnough = chosen.allSatisfy {
                abs($0.minuteStart.timeIntervalSince(candidate.minuteStart)) >= minGap
            }
            if farEnough {
                chosen.append(candidate)
            }
            if chosen.count >= 3 { break }
        }
        chosen.sort { $0.minuteStart < $1.minuteStart }
        return chosen.enumerated().map { index, point in
            ChartLabel(point: point, position: index % 2 == 0 ? .top : .bottom)
        }
    }

    private static func timeLabel(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}
