import Foundation

public struct UsageMetrics: Equatable, Sendable {
    public var freshInputTokens: Int64
    public var cacheReadTokens: Int64
    public var cacheWriteTokens: Int64
    public var outputTokens: Int64
    public var reasoningTokens: Int64
    public var requestCount: Int
    public var requestCountKnown: Bool
    public var estimatedUSD: Double
    public var costPartial: Bool

    public var totalTokens: Int64 {
        freshInputTokens
            + cacheReadTokens
            + cacheWriteTokens
            + outputTokens
            + reasoningTokens
    }

    public var cacheHitRate: Double? {
        let input = freshInputTokens + cacheReadTokens + cacheWriteTokens
        guard input > 0 else { return nil }
        return Double(cacheReadTokens) / Double(input)
    }

    public init(
        freshInputTokens: Int64 = 0,
        cacheReadTokens: Int64 = 0,
        cacheWriteTokens: Int64 = 0,
        outputTokens: Int64 = 0,
        reasoningTokens: Int64 = 0,
        requestCount: Int = 0,
        requestCountKnown: Bool = true,
        estimatedUSD: Double = 0,
        costPartial: Bool = false
    ) {
        self.freshInputTokens = freshInputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.outputTokens = outputTokens
        self.reasoningTokens = reasoningTokens
        self.requestCount = requestCount
        self.requestCountKnown = requestCountKnown
        self.estimatedUSD = estimatedUSD
        self.costPartial = costPartial
    }

    public static func + (lhs: UsageMetrics, rhs: UsageMetrics) -> UsageMetrics {
        UsageMetrics(
            freshInputTokens: lhs.freshInputTokens + rhs.freshInputTokens,
            cacheReadTokens: lhs.cacheReadTokens + rhs.cacheReadTokens,
            cacheWriteTokens: lhs.cacheWriteTokens + rhs.cacheWriteTokens,
            outputTokens: lhs.outputTokens + rhs.outputTokens,
            reasoningTokens: lhs.reasoningTokens + rhs.reasoningTokens,
            requestCount: lhs.requestCount + rhs.requestCount,
            requestCountKnown: lhs.requestCountKnown && rhs.requestCountKnown,
            estimatedUSD: lhs.estimatedUSD + rhs.estimatedUSD,
            costPartial: lhs.costPartial || rhs.costPartial
        )
    }
}

public struct UsageTrendPoint: Equatable, Identifiable, Sendable {
    public var bucketStart: Date
    public var metrics: UsageMetrics

    public var id: Date { bucketStart }

    public init(bucketStart: Date, metrics: UsageMetrics = UsageMetrics()) {
        self.bucketStart = bucketStart
        self.metrics = metrics
    }
}

public struct UsageTrendAnnotation: Equatable, Identifiable, Sendable {
    public var source: UsageSource
    public var point: UsageTrendPoint

    public var id: String {
        "\(source.rawValue)-\(point.bucketStart.timeIntervalSince1970)"
    }

    public init(source: UsageSource, point: UsageTrendPoint) {
        self.source = source
        self.point = point
    }
}

public enum UsageTrendAnnotationPicker {
    public static func pick(
        series: [UsageSource: [UsageTrendPoint]],
        limit: Int,
        minimumTimeSeparation: TimeInterval
    ) -> [UsageTrendAnnotation] {
        guard limit > 0 else { return [] }

        let ranked = series
            .flatMap { source, points in
                points
                    .filter { $0.metrics.totalTokens > 0 }
                    .map { UsageTrendAnnotation(source: source, point: $0) }
            }
            .sorted {
                if $0.point.metrics.totalTokens != $1.point.metrics.totalTokens {
                    return $0.point.metrics.totalTokens > $1.point.metrics.totalTokens
                }
                if $0.point.bucketStart != $1.point.bucketStart {
                    return $0.point.bucketStart < $1.point.bucketStart
                }
                return $0.source.rawValue < $1.source.rawValue
            }

        var selected: [UsageTrendAnnotation] = []
        for candidate in ranked {
            let isSeparated = selected.allSatisfy {
                abs(
                    candidate.point.bucketStart.timeIntervalSince(
                        $0.point.bucketStart
                    )
                ) >= minimumTimeSeparation
            }
            guard isSeparated else { continue }
            selected.append(candidate)
            if selected.count == limit { break }
        }
        return selected.sorted {
            if $0.point.bucketStart != $1.point.bucketStart {
                return $0.point.bucketStart < $1.point.bucketStart
            }
            return $0.source.rawValue < $1.source.rawValue
        }
    }
}

public struct SourceUsageStatistics: Equatable, Sendable {
    public var today: UsageMetrics
    public var lastHour: UsageMetrics
    public var last24Hours: UsageMetrics
    public var lastHourTrend: [UsageTrendPoint]
    public var last24HoursTrend: [UsageTrendPoint]

    public init(
        today: UsageMetrics = UsageMetrics(),
        lastHour: UsageMetrics = UsageMetrics(),
        last24Hours: UsageMetrics = UsageMetrics(),
        lastHourTrend: [UsageTrendPoint] = [],
        last24HoursTrend: [UsageTrendPoint] = []
    ) {
        self.today = today
        self.lastHour = lastHour
        self.last24Hours = last24Hours
        self.lastHourTrend = lastHourTrend
        self.last24HoursTrend = last24HoursTrend
    }

    public static let empty = SourceUsageStatistics()

    public static func merge(_ values: [SourceUsageStatistics]) -> SourceUsageStatistics {
        SourceUsageStatistics(
            today: values.reduce(UsageMetrics()) { $0 + $1.today },
            lastHour: values.reduce(UsageMetrics()) { $0 + $1.lastHour },
            last24Hours: values.reduce(UsageMetrics()) { $0 + $1.last24Hours },
            lastHourTrend: mergeTrends(values.map(\.lastHourTrend)),
            last24HoursTrend: mergeTrends(values.map(\.last24HoursTrend))
        )
    }

    private static func mergeTrends(
        _ series: [[UsageTrendPoint]]
    ) -> [UsageTrendPoint] {
        var byStart: [Date: UsageMetrics] = [:]
        for point in series.flatMap({ $0 }) {
            byStart[point.bucketStart, default: UsageMetrics()] =
                byStart[point.bucketStart, default: UsageMetrics()] + point.metrics
        }
        return byStart.keys.sorted().map {
            UsageTrendPoint(bucketStart: $0, metrics: byStart[$0] ?? UsageMetrics())
        }
    }
}

/// Per-model rollup for a single usage source (currently Codex).
public struct ModelUsageBreakdown: Equatable, Identifiable, Sendable {
    /// Short display key: sol / luna / terra / other.
    public var modelKey: String
    /// Canonical model id, e.g. `gpt-5.6-sol`.
    public var modelID: String
    public var today: UsageMetrics
    public var lastHour: UsageMetrics
    public var last24Hours: UsageMetrics

    public var id: String { modelKey }

    public init(
        modelKey: String,
        modelID: String = "",
        today: UsageMetrics = UsageMetrics(),
        lastHour: UsageMetrics = UsageMetrics(),
        last24Hours: UsageMetrics = UsageMetrics()
    ) {
        self.modelKey = modelKey
        self.modelID = modelID.isEmpty ? modelKey : modelID
        self.today = today
        self.lastHour = lastHour
        self.last24Hours = last24Hours
    }

    public static func merge(_ values: [ModelUsageBreakdown]) -> [ModelUsageBreakdown] {
        var byKey: [String: ModelUsageBreakdown] = [:]
        for item in values {
            if let existing = byKey[item.modelKey] {
                byKey[item.modelKey] = ModelUsageBreakdown(
                    modelKey: item.modelKey,
                    modelID: existing.modelID.isEmpty ? item.modelID : existing.modelID,
                    today: existing.today + item.today,
                    lastHour: existing.lastHour + item.lastHour,
                    last24Hours: existing.last24Hours + item.last24Hours
                )
            } else {
                byKey[item.modelKey] = item
            }
        }
        return byKey.values.sorted {
            if $0.today.totalTokens != $1.today.totalTokens {
                return $0.today.totalTokens > $1.today.totalTokens
            }
            if $0.last24Hours.totalTokens != $1.last24Hours.totalTokens {
                return $0.last24Hours.totalTokens > $1.last24Hours.totalTokens
            }
            return $0.modelKey < $1.modelKey
        }
    }
}

public extension UsageMetrics {
    /// All input-side tokens (fresh + cache read + cache write).
    var inputTokens: Int64 {
        freshInputTokens + cacheReadTokens + cacheWriteTokens
    }

    /// Share of `total` as 0…100; nil when denominator is zero.
    func sharePercent(of total: Int64) -> Double? {
        guard total > 0 else { return nil }
        return Double(totalTokens) * 100 / Double(total)
    }
}

public struct TokenBreakdown: Equatable, Sendable {
    public var input: Int64
    public var output: Int64
    public var reasoning: Int64
    public var cacheRead: Int64
    public var cacheWrite: Int64

    public var displayTotal: Int64 {
        input + output + reasoning + cacheRead + cacheWrite
    }

    public init(input: Int64 = 0, output: Int64 = 0, reasoning: Int64 = 0, cacheRead: Int64 = 0, cacheWrite: Int64 = 0) {
        self.input = input
        self.output = output
        self.reasoning = reasoning
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
    }
}

public struct UsageEvent: Equatable, Sendable, Identifiable {
    public var id: String
    public var source: UsageSource
    public var sessionID: String
    public var timestamp: Date
    public var providerID: String
    public var modelID: String
    public var tokens: TokenBreakdown
    public var costUSD: Double?
    public var requestCountContribution: Int
    public var requestCountKnown: Bool

    public init(
        id: String,
        source: UsageSource,
        sessionID: String,
        timestamp: Date,
        providerID: String,
        modelID: String,
        tokens: TokenBreakdown,
        costUSD: Double? = nil,
        requestCountContribution: Int = 1,
        requestCountKnown: Bool = true
    ) {
        self.id = id
        self.source = source
        self.sessionID = sessionID
        self.timestamp = timestamp
        self.providerID = providerID
        self.modelID = modelID
        self.tokens = tokens
        self.costUSD = costUSD
        self.requestCountContribution = requestCountContribution
        self.requestCountKnown = requestCountKnown
    }
}

public enum TaskConfidence: String, Sendable {
    case exact
    case inferred
    case recent
}

public struct SourceSnapshot: Equatable, Sendable {
    public var source: UsageSource
    public var quota: QuotaSnapshot?
    public var rollingUsage: RollingUsage
    public var minuteUsage: [MinuteUsagePoint]
    public var hourSummary: HourUsageSummary
    public var usageStatistics: SourceUsageStatistics
    /// Model-level breakdown (Codex sol/luna/…). Empty when not computed.
    public var modelBreakdowns: [ModelUsageBreakdown]
    public var tasks: [IslandTask]
    public var health: [CollectorHealth]

    public init(
        source: UsageSource,
        quota: QuotaSnapshot? = nil,
        rollingUsage: RollingUsage,
        minuteUsage: [MinuteUsagePoint] = [],
        hourSummary: HourUsageSummary = .empty,
        usageStatistics: SourceUsageStatistics = .empty,
        modelBreakdowns: [ModelUsageBreakdown] = [],
        tasks: [IslandTask] = [],
        health: [CollectorHealth] = []
    ) {
        self.source = source
        self.quota = quota
        self.rollingUsage = rollingUsage
        self.minuteUsage = minuteUsage
        self.hourSummary = hourSummary
        self.usageStatistics = usageStatistics
        self.modelBreakdowns = modelBreakdowns
        self.tasks = tasks
        self.health = health
    }

    public static func mergeSameSource(
        _ snapshots: [SourceSnapshot],
        now: Date
    ) -> SourceSnapshot? {
        guard let first = snapshots.first,
              snapshots.allSatisfy({ $0.source == first.source })
        else { return nil }

        let rolling = snapshots.reduce(RollingUsage.empty(now: now)) { partial, snapshot in
            RollingUsage(
                windowStart: min(partial.windowStart, snapshot.rollingUsage.windowStart),
                windowEnd: max(partial.windowEnd, snapshot.rollingUsage.windowEnd),
                inputTokens: partial.inputTokens + snapshot.rollingUsage.inputTokens,
                cachedInputTokens: partial.cachedInputTokens + snapshot.rollingUsage.cachedInputTokens,
                outputTokens: partial.outputTokens + snapshot.rollingUsage.outputTokens,
                totalTokens: partial.totalTokens + snapshot.rollingUsage.totalTokens,
                estimatedUSD: partial.estimatedUSD + snapshot.rollingUsage.estimatedUSD,
                costPartial: partial.costPartial || snapshot.rollingUsage.costPartial
            )
        }

        var minuteBuckets: [Date: MinuteUsagePoint] = [:]
        for point in snapshots.flatMap(\.minuteUsage) {
            let previous = minuteBuckets[point.minuteStart]
            minuteBuckets[point.minuteStart] = MinuteUsagePoint(
                minuteStart: point.minuteStart,
                totalTokens: (previous?.totalTokens ?? 0) + point.totalTokens,
                estimatedUSD: (previous?.estimatedUSD ?? 0) + point.estimatedUSD,
                costPartial: (previous?.costPartial ?? false) || point.costPartial
            )
        }

        var tasksByID: [String: IslandTask] = [:]
        for task in snapshots.flatMap(\.tasks) {
            if let existing = tasksByID[task.id],
               existing.lastActivityAt >= task.lastActivityAt {
                continue
            }
            tasksByID[task.id] = task
        }

        let hourTotal = snapshots.reduce(Int64(0)) { $0 + $1.hourSummary.totalTokens }
        let hourCost = snapshots.reduce(0.0) { $0 + $1.hourSummary.estimatedUSD }

        return SourceSnapshot(
            source: first.source,
            quota: snapshots.compactMap(\.quota).first(where: { !$0.windows.isEmpty }),
            rollingUsage: rolling,
            minuteUsage: minuteBuckets.keys.sorted().compactMap { minuteBuckets[$0] },
            hourSummary: HourUsageSummary(
                totalTokens: hourTotal,
                estimatedUSD: hourCost,
                costPartial: snapshots.contains { $0.hourSummary.costPartial },
                modelShares: []
            ),
            usageStatistics: SourceUsageStatistics.merge(
                snapshots.map(\.usageStatistics)
            ),
            modelBreakdowns: ModelUsageBreakdown.merge(
                snapshots.flatMap(\.modelBreakdowns)
            ),
            tasks: tasksByID.values.sorted {
                if $0.lastActivityAt != $1.lastActivityAt {
                    return $0.lastActivityAt > $1.lastActivityAt
                }
                return $0.id < $1.id
            },
            health: snapshots.flatMap(\.health)
        )
    }
}

public struct UsageChartSeries: Equatable, Identifiable, Sendable {
    public var source: UsageSource
    public var points: [MinuteUsagePoint]
    public var summary: HourUsageSummary

    public var id: UsageSource { source }
}

public struct UnifiedSnapshot: Equatable, Sendable {
    public var observedAt: Date
    public var sources: [UsageSource: SourceSnapshot]
    public var combinedUsage: RollingUsage
    public var combinedMinuteUsage: [MinuteUsagePoint]
    public var allTasks: [IslandTask]

    public init(
        observedAt: Date,
        sources: [UsageSource: SourceSnapshot] = [:],
        combinedUsage: RollingUsage,
        combinedMinuteUsage: [MinuteUsagePoint] = [],
        allTasks: [IslandTask] = []
    ) {
        self.observedAt = observedAt
        self.sources = sources
        self.combinedUsage = combinedUsage
        self.combinedMinuteUsage = combinedMinuteUsage
        self.allTasks = allTasks
    }

    public var runningCount: Int { allTasks.count }

    public var combinedHourSummary: HourUsageSummary {
        HourUsageSummary(
            totalTokens: sources.values.reduce(0) { $0 + $1.hourSummary.totalTokens },
            estimatedUSD: sources.values.reduce(0) { $0 + $1.hourSummary.estimatedUSD },
            costPartial: sources.values.contains { $0.hourSummary.costPartial },
            modelShares: []
        )
    }

    public var combinedUsageStatistics: SourceUsageStatistics {
        SourceUsageStatistics.merge(sources.values.map(\.usageStatistics))
    }

    public var chartSeries: [UsageChartSeries] {
        UsageSource.allCases.compactMap { source in
            guard let snapshot = sources[source] else { return nil }
            return UsageChartSeries(
                source: source,
                points: snapshot.minuteUsage,
                summary: snapshot.hourSummary
            )
        }
    }

    public func visibleTasks(limit: Int) -> [IslandTask] {
        guard limit > 0 else { return [] }
        let sorted = allTasks.sorted {
            if $0.lastActivityAt != $1.lastActivityAt {
                return $0.lastActivityAt > $1.lastActivityAt
            }
            return $0.id < $1.id
        }

        let activeSources = UsageSource.allCases.filter { source in
            sorted.contains { $0.source == source }
        }
        guard activeSources.count > 1, limit >= activeSources.count else {
            return Array(sorted.prefix(limit))
        }

        var selected: [IslandTask] = activeSources.compactMap { source in
            sorted.first { $0.source == source }
        }
        let selectedIDs = Set(selected.map(\.id))
        selected.append(contentsOf: sorted.filter { !selectedIDs.contains($0.id) }.prefix(limit - selected.count))
        selected.sort {
            if $0.lastActivityAt != $1.lastActivityAt {
                return $0.lastActivityAt > $1.lastActivityAt
            }
            return $0.id < $1.id
        }
        return selected
    }

    public func freshness(now: Date = Date()) -> Freshness {
        let age = now.timeIntervalSince(observedAt)
        if age < 30 { return .live }
        if age < 90 { return .stale }
        return .missing
    }

    public static func placeholder(now: Date = Date()) -> UnifiedSnapshot {
        UnifiedSnapshot(observedAt: .distantPast, combinedUsage: .empty(now: now))
    }

    public static func merge(codex: SourceSnapshot?, opencode: SourceSnapshot?, now: Date) -> UnifiedSnapshot {
        merge(codex: codex, opencode: opencode, grok: nil, now: now)
    }

    public static func merge(
        codex: SourceSnapshot?,
        opencode: SourceSnapshot?,
        grok: SourceSnapshot?,
        now: Date
    ) -> UnifiedSnapshot {
        var snapshots: [SourceSnapshot] = []
        if let codex { snapshots.append(codex) }
        if let opencode { snapshots.append(opencode) }
        if let grok { snapshots.append(grok) }
        return merge(snapshots, now: now)
    }

    public static func merge(_ snapshots: [SourceSnapshot], now: Date) -> UnifiedSnapshot {
        guard let first = snapshots.first else {
            return UnifiedSnapshot(observedAt: now, combinedUsage: .empty(now: now))
        }

        var sources: [UsageSource: SourceSnapshot] = [:]
        var allTasks: [IslandTask] = []
        var combinedUsage = first.rollingUsage
        var combinedMinute = first.minuteUsage
        var isFirst = true

        for snap in snapshots {
            sources[snap.source] = snap
            allTasks += snap.tasks
            if isFirst {
                isFirst = false
                continue
            }
            combinedUsage = RollingUsage(
                windowStart: min(combinedUsage.windowStart, snap.rollingUsage.windowStart),
                windowEnd: max(combinedUsage.windowEnd, snap.rollingUsage.windowEnd),
                inputTokens: combinedUsage.inputTokens + snap.rollingUsage.inputTokens,
                cachedInputTokens: combinedUsage.cachedInputTokens + snap.rollingUsage.cachedInputTokens,
                outputTokens: combinedUsage.outputTokens + snap.rollingUsage.outputTokens,
                totalTokens: combinedUsage.totalTokens + snap.rollingUsage.totalTokens,
                estimatedUSD: combinedUsage.estimatedUSD + snap.rollingUsage.estimatedUSD,
                costPartial: combinedUsage.costPartial || snap.rollingUsage.costPartial
            )
            combinedMinute = mergeMinuteSeries(combinedMinute, snap.minuteUsage)
        }

        allTasks.sort {
            if $0.lastActivityAt != $1.lastActivityAt { return $0.lastActivityAt > $1.lastActivityAt }
            return $0.id < $1.id
        }

        return UnifiedSnapshot(
            observedAt: now,
            sources: sources,
            combinedUsage: combinedUsage,
            combinedMinuteUsage: combinedMinute,
            allTasks: allTasks
        )
    }

    public func retainingSuccessfulData(
        from previous: UnifiedSnapshot
    ) -> UnifiedSnapshot {
        var retainedSources = sources
        for (source, current) in sources {
            guard let old = previous.sources[source] else { continue }
            var retained = current

            if current.health.contains(where: {
                $0.collector == .tokens && $0.status == .error
            }) {
                retained.rollingUsage = old.rollingUsage
                retained.minuteUsage = old.minuteUsage
                retained.hourSummary = old.hourSummary
                retained.usageStatistics = old.usageStatistics
                retained.modelBreakdowns = old.modelBreakdowns
            }
            if current.health.contains(where: {
                $0.collector == .quota && $0.status == .error
            }) {
                retained.quota = old.quota
            }
            if current.health.contains(where: {
                $0.collector == .tasks && $0.status == .error
            }) {
                retained.tasks = old.tasks
            }
            retainedSources[source] = retained
        }

        // Stable order: codex → opencode → grok (only currently present sources).
        let ordered = UsageSource.allCases.compactMap { retainedSources[$0] }
        return UnifiedSnapshot.merge(ordered, now: observedAt)
    }

    private static func mergeMinuteSeries(
        _ lhs: [MinuteUsagePoint],
        _ rhs: [MinuteUsagePoint]
    ) -> [MinuteUsagePoint] {
        var byMinute: [Date: (tokens: Int64, usd: Double, partial: Bool)] = [:]
        for p in lhs {
            byMinute[p.minuteStart] = (p.totalTokens, p.estimatedUSD, p.costPartial)
        }
        for p in rhs {
            let existing = byMinute[p.minuteStart] ?? (0, 0, false)
            byMinute[p.minuteStart] = (
                existing.tokens + p.totalTokens,
                existing.usd + p.estimatedUSD,
                existing.partial || p.costPartial
            )
        }
        return byMinute.sorted { $0.key < $1.key }.map {
            MinuteUsagePoint(
                minuteStart: $0.key,
                totalTokens: $0.value.tokens,
                estimatedUSD: $0.value.usd,
                costPartial: $0.value.partial
            )
        }
    }
}
