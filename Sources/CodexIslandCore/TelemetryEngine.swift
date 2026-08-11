import Foundation

public struct TelemetryEngine: Sendable {
    public var paths: AppPaths
    private let tokens: TokensCollector

    public init(paths: AppPaths = .defaults(), tokens: TokensCollector = TokensCollector()) {
        self.paths = paths
        self.tokens = tokens
    }

    public func poll(now: Date = Date()) -> IslandSnapshot {
        let (usage, minuteUsage, hourSummary, tokensHealth) = tokens.collect(codexHome: paths.codexHome, now: now)
        let (sessionQuota, sessionQuotaHealth) = tokens.latestQuota(now: now)
        let quota = sessionQuota ?? QuotaSnapshot()
        let quotaHealth = sessionQuotaHealth
            ?? CollectorHealth(
                collector: .quota,
                status: .error,
                checkedAt: now,
                errorCode: .sourceUnavailable
            )
        let (tasks, tasksHealth) = TasksCollector.collect(
            codexHome: paths.codexHome,
            now: now
        )
        return IslandSnapshot(
            observedAt: now,
            quota: quota,
            rollingUsage: usage,
            minuteUsage: minuteUsage,
            hourSummary: hourSummary,
            tasks: tasks,
            health: [quotaHealth, tokensHealth, tasksHealth]
        )
    }

    public func pollSource(now: Date = Date()) -> SourceSnapshot {
        let (usage, minuteUsage, hourSummary, tokensHealth) = tokens.collect(codexHome: paths.codexHome, now: now)
        let usageStatistics = tokens.statistics(now: now)
        let modelBreakdowns = tokens.modelStatistics(now: now)
        let (sessionQuota, sessionQuotaHealth) = tokens.latestQuota(now: now)
        let quota = sessionQuota
        let quotaHealth = sessionQuotaHealth
            ?? CollectorHealth(
                collector: .quota,
                status: .error,
                checkedAt: now,
                errorCode: .sourceUnavailable
            )
        let (tasks, tasksHealth) = TasksCollector.collect(
            codexHome: paths.codexHome,
            now: now
        )
        return SourceSnapshot(
            source: .codex,
            quota: quota,
            rollingUsage: usage,
            minuteUsage: minuteUsage,
            hourSummary: hourSummary,
            usageStatistics: usageStatistics,
            modelBreakdowns: modelBreakdowns,
            tasks: tasks,
            health: [quotaHealth, tokensHealth, tasksHealth]
        )
    }
}
