import Foundation

public struct GrokLocalUsageSnapshot: Equatable, Sendable {
    public var statistics: SourceUsageStatistics
    public var rollingUsage: RollingUsage
    public var minuteUsage: [MinuteUsagePoint]
    public var hourSummary: HourUsageSummary

    public init(
        statistics: SourceUsageStatistics,
        rollingUsage: RollingUsage,
        minuteUsage: [MinuteUsagePoint],
        hourSummary: HourUsageSummary
    ) {
        self.statistics = statistics
        self.rollingUsage = rollingUsage
        self.minuteUsage = minuteUsage
        self.hourSummary = hourSummary
    }
}

public enum GrokLocalUsageParser {
    private struct Event {
        var timestamp: Date
        var metrics: UsageMetrics
    }

    public static func parse(
        data: Data,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> GrokLocalUsageSnapshot? {
        var events: [Event] = []
        var sawUsageEvent = false
        var identities: Set<String> = []

        for line in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
            guard
                let root = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                root["msg"] as? String == "shell.turn.inference_done",
                let timestamp = ISO8601Parsing.date(from: root["ts"] as? String ?? ""),
                let context = root["ctx"] as? [String: Any],
                let prompt = int64(context["prompt_tokens"]),
                let completion = int64(context["completion_tokens"])
            else { continue }

            sawUsageEvent = true
            let sessionID = root["sid"] as? String ?? ""
            let identity = "\(sessionID)|\(timestamp.timeIntervalSince1970)"
            guard identities.insert(identity).inserted else { continue }

            let cached = min(prompt, max(0, int64(context["cached_prompt_tokens"]) ?? 0))
            let reasoning = min(completion, max(0, int64(context["reasoning_tokens"]) ?? 0))
            events.append(
                Event(
                    timestamp: timestamp,
                    metrics: UsageMetrics(
                        freshInputTokens: max(0, prompt - cached),
                        cacheReadTokens: cached,
                        outputTokens: max(0, completion - reasoning),
                        reasoningTokens: reasoning,
                        requestCount: 1,
                        requestCountKnown: true,
                        estimatedUSD: 0,
                        costPartial: true
                    )
                )
            )
        }

        guard sawUsageEvent else { return nil }

        let startOfToday = calendar.startOfDay(for: now)
        let startOfHour = now.addingTimeInterval(-3_600)
        let startOf24Hours = now.addingTimeInterval(-86_400)
        let eligible = events.filter { $0.timestamp <= now }
        let today = sum(eligible.filter { $0.timestamp >= startOfToday })
        let lastHour = sum(eligible.filter { $0.timestamp >= startOfHour })
        let last24Hours = sum(eligible.filter { $0.timestamp >= startOf24Hours })
        let minuteUsage = minuteSeries(
            events: eligible,
            now: now,
            calendar: calendar
        )
        let hourTrend = trend(
            events: eligible,
            now: now,
            count: 60,
            component: .minute,
            calendar: calendar
        )
        let dayTrend = trend(
            events: eligible,
            now: now,
            count: 24,
            component: .hour,
            calendar: calendar
        )

        return GrokLocalUsageSnapshot(
            statistics: SourceUsageStatistics(
                today: today,
                lastHour: lastHour,
                last24Hours: last24Hours,
                lastHourTrend: hourTrend,
                last24HoursTrend: dayTrend
            ),
            rollingUsage: RollingUsage(
                windowStart: startOf24Hours,
                windowEnd: now,
                inputTokens: last24Hours.freshInputTokens,
                cachedInputTokens: last24Hours.cacheReadTokens,
                outputTokens: last24Hours.outputTokens + last24Hours.reasoningTokens,
                totalTokens: last24Hours.totalTokens,
                estimatedUSD: 0,
                costPartial: true
            ),
            minuteUsage: minuteUsage,
            hourSummary: HourUsageSummary(
                totalTokens: lastHour.totalTokens,
                estimatedUSD: 0,
                costPartial: true
            )
        )
    }

    private static func sum(_ events: [Event]) -> UsageMetrics {
        events.reduce(UsageMetrics()) { $0 + $1.metrics }
    }

    private static func minuteSeries(
        events: [Event],
        now: Date,
        calendar: Calendar
    ) -> [MinuteUsagePoint] {
        let points = trend(
            events: events,
            now: now,
            count: 60,
            component: .minute,
            calendar: calendar
        )
        return points.map {
            MinuteUsagePoint(
                minuteStart: $0.bucketStart,
                totalTokens: $0.metrics.totalTokens,
                estimatedUSD: $0.metrics.estimatedUSD,
                costPartial: $0.metrics.costPartial
            )
        }
    }

    private static func trend(
        events: [Event],
        now: Date,
        count: Int,
        component: Calendar.Component,
        calendar: Calendar
    ) -> [UsageTrendPoint] {
        guard
            let end = calendar.dateInterval(
                of: component == .minute ? .minute : .hour,
                for: now
            )?.start
        else { return [] }

        var buckets: [Date: UsageMetrics] = [:]
        for event in events {
            guard
                let bucket = calendar.dateInterval(
                    of: component == .minute ? .minute : .hour,
                    for: event.timestamp
                )?.start
            else { continue }
            buckets[bucket, default: UsageMetrics()] =
                buckets[bucket, default: UsageMetrics()] + event.metrics
        }

        return (0..<count).reversed().compactMap { offset in
            guard
                let start = calendar.date(
                    byAdding: component,
                    value: -offset,
                    to: end
                )
            else { return nil }
            return UsageTrendPoint(
                bucketStart: start,
                metrics: buckets[start] ?? UsageMetrics()
            )
        }
    }

    private static func int64(_ raw: Any?) -> Int64? {
        switch raw {
        case let value as Int:
            return Int64(value)
        case let value as Int64:
            return value
        case let value as NSNumber:
            return value.int64Value
        case let value as String:
            return Int64(value)
        default:
            return nil
        }
    }
}
