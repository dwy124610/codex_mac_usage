import Foundation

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

    public init(id: String, source: UsageSource, sessionID: String, timestamp: Date, providerID: String, modelID: String, tokens: TokenBreakdown, costUSD: Double? = nil) {
        self.id = id
        self.source = source
        self.sessionID = sessionID
        self.timestamp = timestamp
        self.providerID = providerID
        self.modelID = modelID
        self.tokens = tokens
        self.costUSD = costUSD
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
    public var tasks: [IslandTask]
    public var health: [CollectorHealth]

    public init(
        source: UsageSource,
        quota: QuotaSnapshot? = nil,
        rollingUsage: RollingUsage,
        minuteUsage: [MinuteUsagePoint] = [],
        hourSummary: HourUsageSummary = .empty,
        tasks: [IslandTask] = [],
        health: [CollectorHealth] = []
    ) {
        self.source = source
        self.quota = quota
        self.rollingUsage = rollingUsage
        self.minuteUsage = minuteUsage
        self.hourSummary = hourSummary
        self.tasks = tasks
        self.health = health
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

    public static func merge(codex: SourceSnapshot, opencode: SourceSnapshot?, now: Date) -> UnifiedSnapshot {
        var sources: [UsageSource: SourceSnapshot] = [.codex: codex]
        var allTasks = codex.tasks
        var combinedUsage = codex.rollingUsage
        var combinedMinute = codex.minuteUsage

        if let oc = opencode {
            sources[.opencode] = oc
            allTasks += oc.tasks
            combinedUsage = RollingUsage(
                windowStart: min(codex.rollingUsage.windowStart, oc.rollingUsage.windowStart),
                windowEnd: max(codex.rollingUsage.windowEnd, oc.rollingUsage.windowEnd),
                inputTokens: codex.rollingUsage.inputTokens + oc.rollingUsage.inputTokens,
                cachedInputTokens: codex.rollingUsage.cachedInputTokens + oc.rollingUsage.cachedInputTokens,
                outputTokens: codex.rollingUsage.outputTokens + oc.rollingUsage.outputTokens,
                totalTokens: codex.rollingUsage.totalTokens + oc.rollingUsage.totalTokens,
                estimatedUSD: codex.rollingUsage.estimatedUSD + oc.rollingUsage.estimatedUSD,
                costPartial: codex.rollingUsage.costPartial || oc.rollingUsage.costPartial
            )
            combinedMinute = mergeMinuteSeries(codex: codex.minuteUsage, opencode: oc.minuteUsage)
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

    private static func mergeMinuteSeries(codex: [MinuteUsagePoint], opencode: [MinuteUsagePoint]) -> [MinuteUsagePoint] {
        var byMinute: [Date: (tokens: Int64, usd: Double, partial: Bool)] = [:]
        for p in codex {
            byMinute[p.minuteStart] = (p.totalTokens, p.estimatedUSD, p.costPartial)
        }
        for p in opencode {
            let existing = byMinute[p.minuteStart] ?? (0, 0, false)
            byMinute[p.minuteStart] = (
                existing.tokens + p.totalTokens,
                existing.usd + p.estimatedUSD,
                existing.partial || p.costPartial
            )
        }
        return byMinute.sorted { $0.key < $1.key }.map {
            MinuteUsagePoint(minuteStart: $0.key, totalTokens: $0.value.tokens, estimatedUSD: $0.value.usd, costPartial: $0.value.partial)
        }
    }
}
