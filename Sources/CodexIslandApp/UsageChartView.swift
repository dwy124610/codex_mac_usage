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
}

struct UsageChartView: View {
    let points: [MinuteUsagePoint]
    let summary: HourUsageSummary
    @State private var sourceFilter: ChartFilter = .all
    var codexPoints: [MinuteUsagePoint]?
    var opencodePoints: [MinuteUsagePoint]?
    var opencodeSummary: HourUsageSummary?

    private var activePoints: [MinuteUsagePoint] {
        switch sourceFilter {
        case .all: points
        case .codex: codexPoints ?? points
        case .opencode: opencodePoints ?? []
        }
    }

    private var activeSummary: HourUsageSummary {
        switch sourceFilter {
        case .all: summary
        case .codex: summary
        case .opencode: opencodeSummary ?? summary
        }
    }

    private var lineColor: Color {
        switch sourceFilter {
        case .all, .codex: IslandTheme.goldBright
        case .opencode: IslandTheme.openCode
        }
    }

    private var areaColor: Color {
        switch sourceFilter {
        case .all, .codex: IslandTheme.gold
        case .opencode: IslandTheme.openCode
        }
    }

    private var labels: [ChartLabel] {
        Self.pickLabels(in: activePoints)
    }

    private var yMax: Double {
        let peak = activePoints.map(\.totalTokens).max() ?? 0
        return max(1, Double(peak) * 1.5)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(activeSummary.caption)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(lineColor)
                    .lineLimit(2)
                    .minimumScaleFactor(0.78)
                    .fixedSize(horizontal: false, vertical: true)
                    .shadow(color: .black.opacity(0.7), radius: 1.2, y: 0.5)
                Spacer(minLength: 0)
                if codexPoints != nil || opencodePoints != nil {
                    Picker("来源", selection: $sourceFilter) {
                        ForEach(ChartFilter.allCases, id: \.self) { f in
                            Text(f.label).tag(f)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 200)
                    .scaleEffect(0.7)
                }
            }

            if activePoints.allSatisfy({ $0.totalTokens == 0 }) {
                Text("暂无分钟级曲线")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(lineColor.opacity(0.7))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .center)
            } else {
                Chart {
                    ForEach(activePoints) { point in
                        LineMark(
                            x: .value("分钟", point.minuteStart),
                            y: .value("Token", point.totalTokens)
                        )
                        .foregroundStyle(lineColor)
                        .interpolationMethod(.catmullRom)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))

                        AreaMark(
                            x: .value("分钟", point.minuteStart),
                            y: .value("Token", point.totalTokens)
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [areaColor.opacity(0.22), .clear],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .interpolationMethod(.catmullRom)
                    }

                    ForEach(labels) { item in
                        PointMark(
                            x: .value("分钟", item.point.minuteStart),
                            y: .value("Token", item.point.totalTokens)
                        )
                        .symbolSize(20)
                        .foregroundStyle(lineColor)
                        .annotation(position: item.position, spacing: 3) {
                            VStack(spacing: 0) {
                                Text(ResetFormatting.tokens(item.point.totalTokens))
                                    .font(.system(size: 8, weight: .bold, design: .rounded))
                                    .foregroundStyle(Color.white)
                                if item.point.estimatedUSD > 0 {
                                    Text(ResetFormatting.usd(item.point.estimatedUSD, partial: item.point.costPartial))
                                        .font(.system(size: 7, weight: .semibold, design: .rounded))
                                        .foregroundStyle(lineColor.opacity(0.8))
                                }
                            }
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(Color.black.opacity(0.75))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .stroke(lineColor.opacity(0.3), lineWidth: 0.5)
                            )
                        }
                    }
                }
                .chartYScale(domain: 0 ... yMax)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.35))
                            .foregroundStyle(lineColor.opacity(0.12))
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
                            .foregroundStyle(lineColor.opacity(0.10))
                        AxisValueLabel {
                            if let n = value.as(Int64.self) {
                                Text(ResetFormatting.tokens(n))
                                    .font(.system(size: 7, weight: .semibold, design: .rounded))
                                    .foregroundStyle(IslandTheme.muted.opacity(0.85))
                            } else if let n = value.as(Double.self) {
                                Text(ResetFormatting.tokens(Int64(n)))
                                    .font(.system(size: 7, weight: .semibold, design: .rounded))
                                    .foregroundStyle(IslandTheme.muted.opacity(0.85))
                            }
                        }
                    }
                }
                .chartLegend(.hidden)
                .frame(height: 60)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(IslandTheme.card.opacity(0.9), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(lineColor.opacity(0.14), lineWidth: 0.6)
        )
        .clipped()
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
