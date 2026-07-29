import Foundation

/// Collects Grok quota (billing), token usage (Sub2API gateway), and active tasks.
public actor GrokCollector {
    public static let refreshInterval: TimeInterval = 60

    private var cachedQuota: (QuotaSnapshot, CollectorHealth)?
    private var cachedUsage: CachedUsage?
    private var lastQuotaAttemptAt: Date?
    private var lastUsageAttemptAt: Date?

    private struct CachedUsage {
        var statistics: SourceUsageStatistics
        var rolling: RollingUsage
        var minutes: [MinuteUsagePoint]
        var hourSummary: HourUsageSummary
        var health: CollectorHealth
    }

    public init() {}

    public func snapshot(now: Date = Date()) async -> SourceSnapshot {
        async let quotaResult = collectQuota(now: now)
        async let usageResult = collectUsage(now: now)
        let (quota, quotaHealth) = await quotaResult
        let usage = await usageResult
        let (tasks, tasksHealth) = GrokTasksCollector.collect(now: now)

        return SourceSnapshot(
            source: .grok,
            quota: quota,
            rollingUsage: usage.rolling,
            minuteUsage: usage.minutes,
            hourSummary: usage.hourSummary,
            usageStatistics: usage.statistics,
            tasks: tasks,
            health: [quotaHealth, usage.health, tasksHealth]
        )
    }

    private func collectQuota(now: Date) async -> (QuotaSnapshot, CollectorHealth) {
        if
            let cachedQuota,
            let lastQuotaAttemptAt,
            now.timeIntervalSince(lastQuotaAttemptAt) < Self.refreshInterval
        {
            return cachedQuota
        }
        lastQuotaAttemptAt = now

        do {
            let credentials = try GrokCredentialsStore.load()
            let billing = try await BillingFetcher.fetch(credentials: credentials)
            let snapshot = QuotaSnapshot(windows: [
                QuotaWindow(
                    kind: .weekly,
                    usedPercent: billing.usedPercent,
                    resetsAt: billing.resetsAt
                )
            ])
            let health = CollectorHealth(collector: .quota, status: .ok, checkedAt: now)
            let result = (snapshot, health)
            cachedQuota = result
            return result
        } catch {
            if let fallback = Self.loadLatestQuota(now: now) {
                cachedQuota = fallback
                return fallback
            }
            let result = (
                QuotaSnapshot(),
                CollectorHealth(
                    collector: .quota,
                    status: .error,
                    checkedAt: now,
                    errorCode: Self.quotaErrorCode(for: error)
                )
            )
            cachedQuota = result
            return result
        }
    }

    private func collectUsage(now: Date) async -> CachedUsage {
        if
            let cachedUsage,
            let lastUsageAttemptAt,
            now.timeIntervalSince(lastUsageAttemptAt) < Self.refreshInterval
        {
            return cachedUsage
        }
        lastUsageAttemptAt = now

        do {
            let config = try GatewayConfigStore.load()
            let snap = try await GatewayUsageFetcher.fetch(
                config: config,
                range: .last24h,
                now: now
            )
            let built = Self.buildUsage(from: snap, now: now)
            cachedUsage = built
            return built
        } catch {
            if let local = Self.loadLocalUsage(now: now) {
                cachedUsage = local
                return local
            }
            if let cachedUsage { return cachedUsage }
            let empty = CachedUsage(
                statistics: .empty,
                rolling: .empty(now: now),
                minutes: Self.emptyMinuteSeries(now: now),
                hourSummary: .empty,
                health: CollectorHealth(
                    collector: .tokens,
                    status: .error,
                    checkedAt: now,
                    errorCode: Self.usageErrorCode(for: error)
                )
            )
            cachedUsage = empty
            return empty
        }
    }

    private static func loadLocalUsage(now: Date) -> CachedUsage? {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".grok/logs/unified.jsonl")
        guard
            let data = try? Data(contentsOf: url),
            let usage = GrokLocalUsageParser.parse(data: data, now: now)
        else { return nil }

        return CachedUsage(
            statistics: usage.statistics,
            rolling: usage.rollingUsage,
            minutes: usage.minuteUsage,
            hourSummary: usage.hourSummary,
            health: CollectorHealth(
                collector: .tokens,
                status: .ok,
                checkedAt: now
            )
        )
    }

    private static func buildUsage(from snap: GatewayUsageSnapshot, now: Date) -> CachedUsage {
        let today = metrics(from: snap.today)
        let last24 = metrics(from: snap.rangeTotal)
        // Gateway only exposes day-level data; approximate the last hour from TPM when present.
        let lastHour: UsageMetrics
        if let tpm = snap.tpm, tpm > 0 {
            lastHour = UsageMetrics(
                freshInputTokens: Int64(tpm * 60),
                requestCount: max(1, (snap.rpm ?? 0) * 60),
                requestCountKnown: snap.rpm != nil,
                estimatedUSD: 0,
                costPartial: true
            )
        } else {
            lastHour = UsageMetrics()
        }

        let statistics = SourceUsageStatistics(
            today: today,
            lastHour: lastHour,
            last24Hours: last24,
            lastHourTrend: emptyTrend(minutes: 60, now: now, lastHour: lastHour),
            last24HoursTrend: dailyTrend(snap: snap, now: now)
        )

        let rolling = RollingUsage(
            windowStart: now.addingTimeInterval(-24 * 3600),
            windowEnd: now,
            inputTokens: last24.freshInputTokens,
            cachedInputTokens: last24.cacheReadTokens,
            outputTokens: last24.outputTokens,
            totalTokens: last24.totalTokens,
            estimatedUSD: last24.estimatedUSD,
            costPartial: last24.costPartial
        )

        return CachedUsage(
            statistics: statistics,
            rolling: rolling,
            minutes: emptyMinuteSeries(now: now),
            hourSummary: HourUsageSummary(
                totalTokens: lastHour.totalTokens,
                estimatedUSD: lastHour.estimatedUSD,
                costPartial: lastHour.costPartial,
                modelShares: snap.models.prefix(3).map {
                    let total = max(1, snap.models.reduce(0) { $0 + $1.totalTokens })
                    return ModelShare(
                        model: $0.model,
                        percent: Double($0.totalTokens) / Double(total) * 100
                    )
                }
            ),
            health: CollectorHealth(collector: .tokens, status: .ok, checkedAt: now)
        )
    }

    private static func metrics(from bucket: GatewayUsageBucket) -> UsageMetrics {
        UsageMetrics(
            freshInputTokens: Int64(bucket.inputTokens),
            cacheReadTokens: Int64(bucket.cacheReadTokens),
            cacheWriteTokens: Int64(bucket.cacheCreationTokens),
            outputTokens: Int64(bucket.outputTokens),
            reasoningTokens: 0,
            requestCount: bucket.requests,
            requestCountKnown: true,
            estimatedUSD: bucket.actualCost,
            costPartial: false
        )
    }

    private static func emptyMinuteSeries(now: Date, minutes: Int = 60) -> [MinuteUsagePoint] {
        let cal = Calendar.current
        let end = cal.dateInterval(of: .minute, for: now)?.start ?? now
        return (0..<minutes).reversed().compactMap { offset in
            guard let start = cal.date(byAdding: .minute, value: -offset, to: end) else {
                return nil
            }
            return MinuteUsagePoint(minuteStart: start)
        }
    }

    private static func emptyTrend(
        minutes: Int,
        now: Date,
        lastHour: UsageMetrics
    ) -> [UsageTrendPoint] {
        let cal = Calendar.current
        let end = cal.dateInterval(of: .minute, for: now)?.start ?? now
        return (0..<minutes).reversed().compactMap { offset -> UsageTrendPoint? in
            guard let start = cal.date(byAdding: .minute, value: -offset, to: end) else {
                return nil
            }
            let metrics = offset == 0 ? lastHour : UsageMetrics()
            return UsageTrendPoint(bucketStart: start, metrics: metrics)
        }
    }

    private static func dailyTrend(
        snap: GatewayUsageSnapshot,
        now: Date
    ) -> [UsageTrendPoint] {
        let cal = Calendar.current
        let endHour = cal.dateInterval(of: .hour, for: now)?.start ?? now
        let fmt = DateFormatter()
        fmt.calendar = cal
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(identifier: snap.timezone) ?? .current
        fmt.dateFormat = "yyyy-MM-dd"

        var byDay: [String: GatewayDailyUsage] = [:]
        for day in snap.daily {
            byDay[day.date] = day
        }

        return (0..<24).reversed().compactMap { offset -> UsageTrendPoint? in
            guard let start = cal.date(byAdding: .hour, value: -offset, to: endHour) else {
                return nil
            }
            let key = fmt.string(from: start)
            let day = byDay[key]
            let metrics: UsageMetrics
            if let day {
                // Spread the day's total evenly across the 24 chart buckets that share the date.
                metrics = UsageMetrics(
                    freshInputTokens: Int64(day.inputTokens) / 24,
                    cacheReadTokens: Int64(day.cacheReadTokens) / 24,
                    cacheWriteTokens: Int64(day.cacheWriteTokens) / 24,
                    outputTokens: Int64(day.outputTokens) / 24,
                    requestCount: max(0, day.requests / 24),
                    estimatedUSD: day.actualCost / 24,
                    costPartial: true
                )
            } else {
                metrics = UsageMetrics()
            }
            return UsageTrendPoint(bucketStart: start, metrics: metrics)
        }
    }

    private static func loadLatestQuota(now: Date) -> (QuotaSnapshot, CollectorHealth)? {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".grok-usage/latest.json")
        guard
            let data = try? Data(contentsOf: url),
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let used = doubleValue(root["usedPercent"])
        else { return nil }

        let resetsAt = ISO8601Parsing.date(from: root["resetsAt"] as? String ?? "")
        let snapshot = QuotaSnapshot(windows: [
            QuotaWindow(kind: .weekly, usedPercent: used, resetsAt: resetsAt)
        ])
        let hasError = (root["error"] as? String)?.isEmpty == false
        return (
            snapshot,
            CollectorHealth(
                collector: .quota,
                status: hasError ? .error : .ok,
                checkedAt: now,
                errorCode: hasError ? .apiUnauthorized : nil
            )
        )
    }

    private static func quotaErrorCode(for error: Error) -> CollectorErrorCode {
        if let billing = error as? BillingError {
            switch billing {
            case .missingCredentials, .tokenExpired:
                return .apiUnauthorized
            case .requestFailed(let status, _) where status == 401 || status == 403:
                return .apiUnauthorized
            case .rpcFailed(16, _):
                return .apiUnauthorized
            default:
                return .apiUnreachable
            }
        }
        if error is AuthError { return .apiUnauthorized }
        return .apiUnreachable
    }

    private static func usageErrorCode(for error: Error) -> CollectorErrorCode {
        if let gateway = error as? GatewayUsageError {
            switch gateway {
            case .missingConfig:
                return .sourceUnavailable
            case .requestFailed(let status, _) where status == 401 || status == 403:
                return .apiUnauthorized
            default:
                return .apiUnreachable
            }
        }
        return .apiUnreachable
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        switch raw {
        case let v as Double: return v
        case let v as Int: return Double(v)
        case let v as NSNumber: return v.doubleValue
        case let v as String: return Double(v)
        default: return nil
        }
    }
}
