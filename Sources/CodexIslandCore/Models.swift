import Foundation

public enum QuotaWindowKind: String, Codable, Sendable, CaseIterable {
    case fiveHour = "five_hour"
    case weekly
}

public struct QuotaWindow: Codable, Equatable, Sendable {
    public var kind: QuotaWindowKind
    public var usedPercent: Double
    public var resetsAt: Date?

    public init(kind: QuotaWindowKind, usedPercent: Double, resetsAt: Date? = nil) {
        self.kind = kind
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
    }
}

public struct QuotaSnapshot: Equatable, Sendable {
    public var windows: [QuotaWindow]

    public init(windows: [QuotaWindow] = []) {
        self.windows = windows
    }

    public func percent(for kind: QuotaWindowKind) -> Double? {
        windows.first(where: { $0.kind == kind })?.usedPercent
    }

    public func window(for kind: QuotaWindowKind) -> QuotaWindow? {
        windows.first(where: { $0.kind == kind })
    }

    public func resetsAt(for kind: QuotaWindowKind) -> Date? {
        windows.first(where: { $0.kind == kind })?.resetsAt
    }
}

public struct RollingUsage: Equatable, Sendable {
    public var windowStart: Date
    public var windowEnd: Date
    public var inputTokens: Int64
    public var cachedInputTokens: Int64
    public var outputTokens: Int64
    public var totalTokens: Int64
    public var estimatedUSD: Double
    public var costPartial: Bool

    public init(
        windowStart: Date,
        windowEnd: Date,
        inputTokens: Int64 = 0,
        cachedInputTokens: Int64 = 0,
        outputTokens: Int64 = 0,
        totalTokens: Int64 = 0,
        estimatedUSD: Double = 0,
        costPartial: Bool = false
    ) {
        self.windowStart = windowStart
        self.windowEnd = windowEnd
        self.inputTokens = inputTokens
        self.cachedInputTokens = cachedInputTokens
        self.outputTokens = outputTokens
        self.totalTokens = totalTokens
        self.estimatedUSD = estimatedUSD
        self.costPartial = costPartial
    }

    public static func empty(now: Date) -> RollingUsage {
        RollingUsage(windowStart: now.addingTimeInterval(-24 * 3600), windowEnd: now)
    }
}

/// One-minute bucket of local Codex usage (tokens + estimated USD).
public struct MinuteUsagePoint: Equatable, Identifiable, Sendable {
    public var minuteStart: Date
    public var totalTokens: Int64
    public var estimatedUSD: Double
    public var costPartial: Bool

    public var id: Date { minuteStart }

    public init(
        minuteStart: Date,
        totalTokens: Int64 = 0,
        estimatedUSD: Double = 0,
        costPartial: Bool = false
    ) {
        self.minuteStart = minuteStart
        self.totalTokens = totalTokens
        self.estimatedUSD = estimatedUSD
        self.costPartial = costPartial
    }
}

public struct ModelShare: Equatable, Sendable {
    public var model: String
    public var percent: Double

    public init(model: String, percent: Double) {
        self.model = model
        self.percent = percent
    }
}

/// Last-hour rollup for the chart caption above the minute series.
public struct HourUsageSummary: Equatable, Sendable {
    public var totalTokens: Int64
    public var estimatedUSD: Double
    public var costPartial: Bool
    public var modelShares: [ModelShare]

    public init(
        totalTokens: Int64 = 0,
        estimatedUSD: Double = 0,
        costPartial: Bool = false,
        modelShares: [ModelShare] = []
    ) {
        self.totalTokens = totalTokens
        self.estimatedUSD = estimatedUSD
        self.costPartial = costPartial
        self.modelShares = modelShares
    }

    public static let empty = HourUsageSummary()

    /// Compact Chinese caption; designed to fit two lines in the island.
    public var caption: String {
        if totalTokens <= 0 {
            return "近1小时暂无用量"
        }
        let tokenPart = ResetFormatting.tokens(totalTokens)
        let costPart = ResetFormatting.usd(estimatedUSD, partial: costPartial)
        var text = "近1小时约 \(tokenPart) tokens，约 \(costPart)"
        if !modelShares.isEmpty {
            let mix = modelShares.prefix(3).map { share in
                "\(Self.shortModel(share.model)) \(Int(share.percent.rounded()))%"
            }.joined(separator: " · ")
            text += "；\(mix)"
        }
        return text
    }

    public static func shortModel(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "未知" }
        if trimmed.hasPrefix("gpt-5.6-") {
            return String(trimmed.dropFirst("gpt-5.6-".count))
        }
        if trimmed == "gpt-5.6" { return "sol" }
        if trimmed.count <= 10 { return trimmed }
        return String(trimmed.prefix(8))
    }
}

public struct IslandTask: Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var startedAt: Date
    public var lastActivityAt: Date
    public var source: UsageSource
    public var confidence: TaskConfidence

    public init(id: String, title: String, startedAt: Date, lastActivityAt: Date, source: UsageSource = .codex, confidence: TaskConfidence = .exact) {
        self.id = id
        self.title = title
        self.startedAt = startedAt
        self.lastActivityAt = lastActivityAt
        self.source = source
        self.confidence = confidence
    }
}

public enum CollectorName: String, Sendable {
    case quota
    case tokens
    case tasks
}

public enum CollectorStatus: String, Sendable {
    case ok
    case error
}

public enum CollectorErrorCode: String, Sendable {
    case sourceUnavailable = "source_unavailable"
    case invalidData = "invalid_data"
    case permissionDenied = "permission_denied"
    case executableMissing = "executable_missing"
    case databaseMissing = "database_missing"
    case databaseBusy = "database_busy"
    case schemaUnsupported = "schema_unsupported"
    case apiUnauthorized = "api_unauthorized"
    case apiUnreachable = "api_unreachable"
    case sseDisconnected = "sse_disconnected"
}

public struct CollectorHealth: Equatable, Sendable {
    public var collector: CollectorName
    public var status: CollectorStatus
    public var checkedAt: Date
    public var errorCode: CollectorErrorCode?

    public init(
        collector: CollectorName,
        status: CollectorStatus,
        checkedAt: Date,
        errorCode: CollectorErrorCode? = nil
    ) {
        self.collector = collector
        self.status = status
        self.checkedAt = checkedAt
        self.errorCode = errorCode
    }
}

public enum Freshness: String, Sendable {
    case live
    case stale
    case missing
}

public struct IslandSnapshot: Equatable, Sendable {
    public var observedAt: Date
    public var quota: QuotaSnapshot
    public var rollingUsage: RollingUsage
    public var minuteUsage: [MinuteUsagePoint]
    public var hourSummary: HourUsageSummary
    public var tasks: [IslandTask]
    public var health: [CollectorHealth]

    public init(
        observedAt: Date,
        quota: QuotaSnapshot = QuotaSnapshot(),
        rollingUsage: RollingUsage,
        minuteUsage: [MinuteUsagePoint] = [],
        hourSummary: HourUsageSummary = .empty,
        tasks: [IslandTask] = [],
        health: [CollectorHealth] = []
    ) {
        self.observedAt = observedAt
        self.quota = quota
        self.rollingUsage = rollingUsage
        self.minuteUsage = minuteUsage
        self.hourSummary = hourSummary
        self.tasks = tasks
        self.health = health
    }

    public var runningCount: Int { tasks.count }

    public func freshness(now: Date = Date()) -> Freshness {
        let age = now.timeIntervalSince(observedAt)
        if age < 30 { return .live }
        if age < 90 { return .stale }
        return .missing
    }

    public static func placeholder(now: Date = Date()) -> IslandSnapshot {
        IslandSnapshot(observedAt: .distantPast, rollingUsage: .empty(now: now))
    }
}
