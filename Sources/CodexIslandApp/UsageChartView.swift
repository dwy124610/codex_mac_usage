import Charts
import SwiftUI
import CodexIslandCore

enum ChartFilter: String, CaseIterable {
    case all
    case codex
    case opencode
    case grok

    var label: String {
        switch self {
        case .all: "全部"
        case .codex: "Codex"
        case .opencode: "OpenCode"
        case .grok: "Grok"
        }
    }

    /// Compact chip text for the crowded chart toolbar.
    var chipLabel: String {
        switch self {
        case .all: "全"
        case .codex: "C"
        case .opencode: "O"
        case .grok: "G"
        }
    }

    var source: UsageSource? {
        switch self {
        case .all: nil
        case .codex: .codex
        case .opencode: .opencode
        case .grok: .grok
        }
    }

    static func filter(for source: UsageSource) -> ChartFilter {
        switch source {
        case .codex: .codex
        case .opencode: .opencode
        case .grok: .grok
        }
    }
}

enum TrendPeriod: String, CaseIterable {
    case lastHour
    case last24Hours

    var label: String {
        switch self {
        case .lastHour: "近1h"
        case .last24Hours: "近24h"
        }
    }

    var chipLabel: String {
        switch self {
        case .lastHour: "1h"
        case .last24Hours: "24h"
        }
    }
}

struct UsageChartView: View {
    let sources: [UsageSource: SourceSnapshot]
    @State private var sourceFilter: ChartFilter = .all
    @State private var period: TrendPeriod = .lastHour

    private struct Series: Identifiable {
        let source: UsageSource
        let points: [UsageTrendPoint]

        var id: UsageSource { source }
    }

    private var availableSources: [UsageSource] {
        UsageSource.allCases.filter { sources[$0] != nil }
    }

    private var availableFilters: [ChartFilter] {
        [.all] + availableSources.map(ChartFilter.filter(for:))
    }

    private var visibleSources: [UsageSource] {
        guard let source = sourceFilter.source else { return availableSources }
        return sources[source] == nil ? [] : [source]
    }

    private var unavailableVisibleSources: [UsageSource] {
        visibleSources.filter { source in
            sources[source]?.health.contains {
                $0.collector == .tokens && $0.status == .error
            } == true
        }
    }

    private var activeSeries: [Series] {
        visibleSources.compactMap { source in
            guard let statistics = sources[source]?.usageStatistics else { return nil }
            let points = period == .lastHour
                ? statistics.lastHourTrend
                : statistics.last24HoursTrend
            return Series(source: source, points: points)
        }
    }

    private var activeStatistics: SourceUsageStatistics {
        SourceUsageStatistics.merge(
            visibleSources.compactMap { sources[$0]?.usageStatistics }
        )
    }

    private var activeMetrics: UsageMetrics {
        period == .lastHour
            ? activeStatistics.lastHour
            : activeStatistics.last24Hours
    }

    private var allPoints: [UsageTrendPoint] {
        activeSeries.flatMap(\.points)
    }

    private var annotations: [UsageTrendAnnotation] {
        UsageTrendAnnotationPicker.pick(
            series: Dictionary(
                uniqueKeysWithValues: activeSeries.map { ($0.source, $0.points) }
            ),
            limit: period == .lastHour ? 3 : 4,
            minimumTimeSeparation: period == .lastHour ? 12 * 60 : 4 * 60 * 60
        )
    }

    private var yMax: Double {
        let peak = allPoints.map(\.metrics.totalTokens).max() ?? 0
        return max(1, Double(peak) * 1.6)
    }

    private var requestCountLabel: String {
        ResetFormatting.requestCount(
            activeMetrics.requestCount,
            known: activeMetrics.requestCountKnown
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            chartHeader

            if allPoints.allSatisfy({ $0.metrics.totalTokens == 0 }) {
                Text(
                    unavailableVisibleSources.count == visibleSources.count
                        ? "来源暂不可用"
                        : "暂无\(period.label)趋势"
                )
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(IslandTheme.muted.opacity(0.7))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                chart
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 6)
        .background(
            IslandTheme.card.opacity(0.82),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(IslandTheme.gold.opacity(0.14), lineWidth: 0.6)
        )
        .onChange(of: availableFilters) { _, filters in
            if !filters.contains(sourceFilter) {
                sourceFilter = .all
            }
        }
    }

    private var chartHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(period.label) \(ResetFormatting.tokens(activeMetrics.totalTokens))")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(headerColor)
                    .monospacedDigit()
                sourceLegend
                Spacer(minLength: 0)
            }

            HStack(spacing: 3) {
                Text(
                    "调用 \(requestCountLabel) · 命中 \(ResetFormatting.hitRate(activeMetrics.cacheHitRate))"
                )
                if !unavailableVisibleSources.isEmpty {
                    Text("· 保留上次结果")
                        .foregroundStyle(IslandTheme.warning)
                }
                Spacer(minLength: 4)
                periodChips
                sourceChips
            }
            .font(.system(size: 7, weight: .semibold, design: .rounded))
            .foregroundStyle(headerColor.opacity(0.7))
            .monospacedDigit()
        }
    }

    private var periodChips: some View {
        HStack(spacing: 2) {
            ForEach(TrendPeriod.allCases, id: \.self) { item in
                chipButton(
                    title: item.chipLabel,
                    selected: period == item,
                    tint: IslandTheme.goldBright
                ) {
                    period = item
                }
            }
        }
    }

    private var sourceChips: some View {
        HStack(spacing: 2) {
            ForEach(availableFilters, id: \.self) { item in
                chipButton(
                    title: item.chipLabel,
                    selected: sourceFilter == item,
                    tint: item.source.map(color(for:)) ?? IslandTheme.goldBright
                ) {
                    sourceFilter = item
                }
            }
        }
    }

    private func chipButton(
        title: String,
        selected: Bool,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 8, weight: .bold, design: .rounded))
                .foregroundStyle(selected ? Color.black : tint.opacity(0.9))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(
                    selected ? tint.opacity(0.95) : tint.opacity(0.14),
                    in: Capsule()
                )
                .overlay(
                    Capsule()
                        .stroke(tint.opacity(selected ? 0.0 : 0.28), lineWidth: 0.5)
                )
        }
        .buttonStyle(.plain)
    }

    private var chart: some View {
        Chart {
            ForEach(activeSeries) { item in
                ForEach(item.points) { point in
                    LineMark(
                        x: .value("时间", point.bucketStart),
                        y: .value("Token", point.metrics.totalTokens),
                        series: .value("来源", item.source.rawValue)
                    )
                    .foregroundStyle(color(for: item.source))
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 1.6))

                    AreaMark(
                        x: .value("时间", point.bucketStart),
                        y: .value("Token", point.metrics.totalTokens),
                        series: .value("来源", item.source.rawValue)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [
                                color(for: item.source).opacity(
                                    sourceFilter == .all ? 0.09 : 0.2
                                ),
                                .clear,
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.catmullRom)
                }
            }

            ForEach(Array(annotations.enumerated()), id: \.element.id) {
                index, annotation in
                PointMark(
                    x: .value("标注时间", annotation.point.bucketStart),
                    y: .value("标注 Token", annotation.point.metrics.totalTokens)
                )
                .foregroundStyle(color(for: annotation.source))
                .symbolSize(18)
                .annotation(
                    position: index.isMultiple(of: 2) ? .top : .bottom,
                    alignment: .center,
                    spacing: 3
                ) {
                    annotationLabel(annotation)
                }
            }
        }
        .chartYScale(domain: 0 ... yMax)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.35))
                    .foregroundStyle(IslandTheme.gold.opacity(0.1))
                AxisValueLabel(anchor: .top) {
                    if let date = value.as(Date.self) {
                        Text(timeLabel(date))
                            .font(.system(size: 7, weight: .semibold))
                            .foregroundStyle(IslandTheme.muted)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.35))
                    .foregroundStyle(IslandTheme.gold.opacity(0.1))
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(ResetFormatting.tokens(Int64(number)))
                            .font(.system(size: 7, weight: .semibold, design: .rounded))
                            .foregroundStyle(IslandTheme.muted.opacity(0.85))
                    }
                }
            }
        }
        .chartLegend(.hidden)
    }

    private func annotationLabel(
        _ annotation: UsageTrendAnnotation
    ) -> some View {
        HStack(spacing: 3) {
            Text(ResetFormatting.tokens(annotation.point.metrics.totalTokens))
            Text(
                ResetFormatting.usd(
                    annotation.point.metrics.estimatedUSD,
                    partial: annotation.point.metrics.costPartial
                )
            )
            .foregroundStyle(color(for: annotation.source).opacity(0.86))
        }
        .font(.system(size: 6.5, weight: .bold, design: .rounded))
        .monospacedDigit()
        .foregroundStyle(Color.white.opacity(0.94))
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(Color.black.opacity(0.82), in: Capsule())
        .overlay(
            Capsule()
                .stroke(color(for: annotation.source).opacity(0.42), lineWidth: 0.5)
        )
    }

    private var sourceLegend: some View {
        HStack(spacing: 4) {
            ForEach(visibleSources, id: \.self) { source in
                HStack(spacing: 2) {
                    Circle()
                        .fill(color(for: source))
                        .frame(width: 4, height: 4)
                    Text(source.shortLabel)
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(color(for: source))
                }
            }
        }
    }

    private var headerColor: Color {
        guard let source = sourceFilter.source else { return IslandTheme.goldBright }
        return color(for: source)
    }

    private func color(for source: UsageSource) -> Color {
        switch source {
        case .codex: IslandTheme.goldBright
        case .opencode: IslandTheme.openCode
        case .grok: IslandTheme.grok
        }
    }

    private func timeLabel(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = period == .lastHour ? "HH:mm" : "HH时"
        return formatter.string(from: date)
    }
}
