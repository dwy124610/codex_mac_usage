import Foundation

public struct OpenCodeCursor: Codable, Sendable {
    public var lastTimeCreatedMS: Int64
    public var lastMessageID: String

    public init(lastTimeCreatedMS: Int64 = 0, lastMessageID: String = "") {
        self.lastTimeCreatedMS = lastTimeCreatedMS
        self.lastMessageID = lastMessageID
    }
}

public final class OpenCodeCollector: @unchecked Sendable {
    public private(set) var dbPath: URL?
    public private(set) var schema: OpenCodeSchemaInfo = .unsupported
    public private(set) var enabled = true
    public var cursor: OpenCodeCursor
    public var events: [UsageEvent]
    public var trackedSessions: [String: (title: String, directory: String)]

    private let sqlite: OpenCodeSQLite
    private let queue: DispatchQueue
    private let maxEventAge: TimeInterval = 25 * 3600

    public init(
        queue: DispatchQueue = DispatchQueue(label: "opencode.collector", qos: .utility)
    ) {
        self.queue = queue
        self.sqlite = OpenCodeSQLite(queue: queue)
        self.cursor = OpenCodeCursor()
        self.events = []
        self.trackedSessions = [:]
    }

    public func openDatabase(userDefinedPath: String? = nil) -> Bool {
        guard let url = OpenCodePaths.discover(userDefined: userDefinedPath) else {
            dbPath = nil
            enabled = false
            return false
        }
        dbPath = url
        enabled = true
        let ok = sqlite.open(url: url)
        schema = sqlite.schema
        guard ok else {
            enabled = false
            return false
        }
        rebuildFull24h(now: Date())
        schema = sqlite.schema
        if sqlite.db == nil {
            enabled = false
            return false
        }
        return true
    }

    public func reopenIfNeeded(now: Date) {
        guard let url = dbPath else {
            _ = openDatabase()
            return
        }
        if sqlite.reconnectIfNeeded(url: url) {
            schema = sqlite.schema
        }
    }

    public func snapshot(now: Date) -> SourceSnapshot {
        guard enabled, let _ = dbPath, schema.level >= .summaryOnly else {
            return emptySnapshot(now: now, error: .sourceUnavailable)
        }
        reopenIfNeeded(now: now)
        incrementalCollect(now: now)
        guard sqlite.db != nil else {
            schema = sqlite.schema
            return emptySnapshot(now: now, error: .sourceUnavailable)
        }

        if events.isEmpty {
            rebuildFull24h(now: now)
        } else {
            // Safety: if events are older than 1h (e.g. after long idle, restart, or stale data),
            // force full rebuild to ensure last 1h window is populated.
            let oneHourAgo = now.addingTimeInterval(-3600.0)
            if events.first?.timestamp ?? now < oneHourAgo {
                rebuildFull24h(now: now)
            }
        }

        pruneEvents(now: now)
        guard sqlite.db != nil else {
            schema = sqlite.schema
            return emptySnapshot(now: now, error: .sourceUnavailable)
        }

        let (rolling, _) = aggregateRolling(now: now)
        let minutes = minuteSeries(now: now, minutes: 60)
        let summary = hourSummary(now: now, minutes: 60)
        let usageStatistics = statistics(now: now)
        let tasks = resolveTasks(now: now)
        guard sqlite.db != nil else {
            schema = sqlite.schema
            return emptySnapshot(now: now, error: .sourceUnavailable)
        }

        let health: CollectorHealth
        if schema.level >= .v1 || !events.isEmpty {
            health = CollectorHealth(collector: .tokens, status: .ok, checkedAt: now)
        } else if schema.level >= .summaryOnly {
            health = CollectorHealth(collector: .tokens, status: .ok, checkedAt: now)
        } else {
            health = CollectorHealth(collector: .tokens, status: .error, checkedAt: now, errorCode: .schemaUnsupported)
        }

        return SourceSnapshot(
            source: .opencode,
            quota: nil,
            rollingUsage: rolling,
            minuteUsage: minutes,
            hourSummary: summary,
            usageStatistics: usageStatistics,
            tasks: tasks,
            health: [health]
        )
    }

    // MARK: - v2: session_message

    public func rebuildFull24h(now: Date) {
        let cutoff = Int64((now.timeIntervalSince1970 - maxEventAge) * 1000)
        let pageSize: Int32 = 2_000
        var rows: [(id: String, sessionID: String, timeCreated: Int64, dataJSON: String, title: String)] = []
        var pageTime = cutoff
        var pageID = ""

        while true {
            let page: [(id: String, sessionID: String, timeCreated: Int64, dataJSON: String, title: String)]
            if schema.level >= .v2 {
                page = sqlite.queryRecentAssistantMessages(
                    since: pageTime,
                    afterID: pageID,
                    limit: pageSize
                )
            } else if schema.level >= .v1 {
                page = sqlite.queryRecentMessagesV1(
                    since: pageTime,
                    afterID: pageID,
                    limit: pageSize
                )
            } else {
                page = []
            }
            guard !page.isEmpty else { break }
            rows.append(contentsOf: page)
            guard let last = page.last else { break }
            pageTime = last.timeCreated
            pageID = last.id
            if page.count < Int(pageSize) { break }
        }

        if rows.isEmpty {
            if schema.level >= .summaryOnly {
                rebuildFromSessions(now: now)
            }
        } else {
            rebuildEvents(from: rows, now: now)
        }
    }

    public func incrementalCollect(now: Date) {
        let pageSize: Int32 = 2_000
        while true {
            let rows: [(id: String, sessionID: String, timeCreated: Int64, dataJSON: String)]
            if schema.level >= .v2 {
                rows = sqlite.queryIncrementalMessages(
                    since: cursor.lastTimeCreatedMS,
                    afterID: cursor.lastMessageID,
                    limit: pageSize
                )
            } else if schema.level >= .v1 {
                rows = sqlite.queryIncrementalMessagesV1(
                    since: cursor.lastTimeCreatedMS,
                    afterID: cursor.lastMessageID,
                    limit: pageSize
                )
            } else {
                return
            }
            guard !rows.isEmpty else { return }
            appendEvents(from: rows, now: now)
            if rows.count < Int(pageSize) { return }
        }
    }

    // MARK: - Summary-only: session table

    private func rebuildFromSessions(now: Date) {
        let cutoff = Int64((now.timeIntervalSince1970 - maxEventAge) * 1000)
        let sessions = sqlite.querySessionSummaries(since: cutoff)
        guard !sessions.isEmpty else { return }
        var newEvents: [UsageEvent] = []
        for s in sessions {
            trackedSessions[s.id] = (s.title, "")
            let ts = Date(timeIntervalSince1970: Double(s.timeCreated) / 1000)
            newEvents.append(UsageEvent(
                id: s.id,
                source: .opencode,
                sessionID: s.id,
                timestamp: ts,
                providerID: "opencode",
                modelID: "unknown",
                tokens: TokenBreakdown(
                    input: s.tokensInput,
                    output: s.tokensOutput,
                    reasoning: s.tokensReasoning,
                    cacheRead: s.tokensCacheRead,
                    cacheWrite: 0
                ),
                costUSD: s.cost,
                requestCountContribution: 0,
                requestCountKnown: false
            ))
            if s.timeCreated > cursor.lastTimeCreatedMS || (s.timeCreated == cursor.lastTimeCreatedMS && s.id > cursor.lastMessageID) {
                cursor.lastTimeCreatedMS = s.timeCreated
                cursor.lastMessageID = s.id
            }
        }
        events = newEvents
    }

    // MARK: - Common event builders

    private func rebuildEvents(from rows: [(id: String, sessionID: String, timeCreated: Int64, dataJSON: String, title: String)], now: Date) {
        var newEvents: [UsageEvent] = []
        var sessions: [String: (String, String)] = [:]
        var maxMS = cursor.lastTimeCreatedMS
        var maxID = cursor.lastMessageID
        for row in rows {
            guard let decoded = OpenCodeMessageDecoder.decode(
                id: row.id,
                sessionID: row.sessionID,
                title: row.title,
                timeCreatedMS: row.timeCreated,
                dataJSON: row.dataJSON
            ) else { continue }
            sessions[decoded.sessionID] = (decoded.title, "")
            newEvents.append(UsageEvent(
                id: decoded.id,
                source: .opencode,
                sessionID: decoded.sessionID,
                timestamp: decoded.timestamp,
                providerID: decoded.providerID ?? "opencode",
                modelID: decoded.modelID ?? "unknown",
                tokens: decoded.tokens,
                costUSD: decoded.cost
            ))
            if row.timeCreated > maxMS || (row.timeCreated == maxMS && row.id > maxID) {
                maxMS = row.timeCreated
                maxID = row.id
            }
        }
        events = newEvents
        trackedSessions = sessions
        cursor.lastTimeCreatedMS = maxMS
        cursor.lastMessageID = maxID
    }

    private func appendEvents(from rows: [(id: String, sessionID: String, timeCreated: Int64, dataJSON: String)], now: Date) {
        var knownIDs = Set(events.map(\.id))
        for row in rows {
            guard knownIDs.insert(row.id).inserted else { continue }
            guard let decoded = OpenCodeMessageDecoder.decode(
                id: row.id,
                sessionID: row.sessionID,
                title: trackedSessions[row.sessionID]?.title ?? "",
                timeCreatedMS: row.timeCreated,
                dataJSON: row.dataJSON
            ) else { continue }
            trackedSessions[decoded.sessionID] = (decoded.title, "")
            events.append(UsageEvent(
                id: decoded.id,
                source: .opencode,
                sessionID: decoded.sessionID,
                timestamp: decoded.timestamp,
                providerID: decoded.providerID ?? "opencode",
                modelID: decoded.modelID ?? "unknown",
                tokens: decoded.tokens,
                costUSD: decoded.cost
            ))
            if row.timeCreated > cursor.lastTimeCreatedMS || (row.timeCreated == cursor.lastTimeCreatedMS && row.id > cursor.lastMessageID) {
                cursor.lastTimeCreatedMS = row.timeCreated
                cursor.lastMessageID = row.id
            }
        }
    }

    // MARK: - Aggregation

    private func aggregateRolling(now: Date) -> (RollingUsage, Bool) {
        let start = now.addingTimeInterval(-24 * 3600)
        var input: Int64 = 0
        var output: Int64 = 0
        var total: Int64 = 0
        var usd: Double = 0
        var partial = false
        for ev in events where ev.timestamp >= start && ev.timestamp <= now {
            input += ev.tokens.input
            output += ev.tokens.output
            total += ev.tokens.displayTotal
            if let cost = ev.costUSD {
                usd += cost
            } else {
                partial = true
            }
        }
        return (
            RollingUsage(
                windowStart: start,
                windowEnd: now,
                inputTokens: input,
                outputTokens: output,
                totalTokens: total,
                estimatedUSD: usd,
                costPartial: partial
            ),
            partial
        )
    }

    private func minuteSeries(now: Date, minutes: Int) -> [MinuteUsagePoint] {
        let calendar = Calendar.current
        let endMinute = calendar.dateInterval(of: .minute, for: now)?.start ?? now
        guard let startMinute = calendar.date(byAdding: .minute, value: -(minutes - 1), to: endMinute) else {
            return []
        }
        var buckets: [Date: (tokens: Int64, usd: Double, partial: Bool)] = [:]
        for ev in events where ev.timestamp >= startMinute && ev.timestamp <= now {
            let minute = calendar.dateInterval(of: .minute, for: ev.timestamp)?.start ?? ev.timestamp
            var cur = buckets[minute] ?? (0, 0, false)
            cur.tokens += ev.tokens.displayTotal
            if let cost = ev.costUSD {
                cur.usd += cost
            } else {
                cur.partial = true
            }
            buckets[minute] = cur
        }
        var points: [MinuteUsagePoint] = []
        points.reserveCapacity(minutes)
        var cursor = startMinute
        for _ in 0..<minutes {
            let bucket = buckets[cursor] ?? (0, 0, false)
            points.append(MinuteUsagePoint(
                minuteStart: cursor,
                totalTokens: bucket.tokens,
                estimatedUSD: bucket.usd,
                costPartial: bucket.partial
            ))
            guard let next = calendar.date(byAdding: .minute, value: 1, to: cursor) else { break }
            cursor = next
        }
        return points
    }

    private func hourSummary(now: Date, minutes: Int) -> HourUsageSummary {
        let start = now.addingTimeInterval(-TimeInterval(minutes) * 60)
        var tokens: Int64 = 0
        var usd: Double = 0
        var partial = false
        var byModel: [String: Int64] = [:]
        for ev in events where ev.timestamp >= start && ev.timestamp <= now {
            let delta = ev.tokens.displayTotal
            tokens += delta
            let key = ev.modelID.isEmpty ? "unknown" : ev.modelID
            byModel[key, default: 0] += delta
            if let cost = ev.costUSD {
                usd += cost
            } else if delta > 0 {
                partial = true
            }
        }
        let shares: [ModelShare]
        if tokens <= 0 {
            shares = []
        } else {
            let ranked = byModel.sorted { $0.value > $1.value }
            var result: [ModelShare] = []
            var namedTokens: Int64 = 0
            for (index, item) in ranked.enumerated() {
                if index >= 3 {
                    let remaining = tokens - namedTokens
                    if remaining > 0 {
                        result.append(ModelShare(model: "其他", percent: Double(remaining) * 100 / Double(tokens)))
                    }
                    break
                }
                let pct = Double(item.value) * 100 / Double(tokens)
                namedTokens += item.value
                result.append(ModelShare(model: item.key, percent: pct))
            }
            shares = result
        }
        return HourUsageSummary(totalTokens: tokens, estimatedUSD: usd, costPartial: partial, modelShares: shares)
    }

    private func statistics(
        now: Date,
        calendar: Calendar = .current
    ) -> SourceUsageStatistics {
        let todayStart = calendar.startOfDay(for: now)
        let hourStart = now.addingTimeInterval(-3600)
        let dayStart = now.addingTimeInterval(-24 * 3600)
        return SourceUsageStatistics(
            today: metrics(from: todayStart, through: now),
            lastHour: metrics(from: hourStart, through: now),
            last24Hours: metrics(from: dayStart, through: now),
            lastHourTrend: trend(
                from: hourStart,
                through: now,
                bucketCount: 60
            ),
            last24HoursTrend: trend(
                from: dayStart,
                through: now,
                bucketCount: 24
            )
        )
    }

    private func metrics(from start: Date, through end: Date) -> UsageMetrics {
        events.reduce(into: UsageMetrics()) { result, event in
            guard event.timestamp >= start, event.timestamp <= end else { return }
            result = result + metrics(for: event)
        }
    }

    private func trend(
        from start: Date,
        through end: Date,
        bucketCount: Int
    ) -> [UsageTrendPoint] {
        guard bucketCount > 0, end > start else { return [] }
        let duration = end.timeIntervalSince(start) / Double(bucketCount)
        var buckets = Array(repeating: UsageMetrics(), count: bucketCount)
        for event in events where event.timestamp >= start && event.timestamp <= end {
            let elapsed = event.timestamp.timeIntervalSince(start)
            let rawIndex = Int(elapsed / duration)
            let index = min(bucketCount - 1, max(0, rawIndex))
            buckets[index] = buckets[index] + metrics(for: event)
        }
        return buckets.enumerated().map { index, metrics in
            UsageTrendPoint(
                bucketStart: start.addingTimeInterval(Double(index) * duration),
                metrics: metrics
            )
        }
    }

    private func metrics(for event: UsageEvent) -> UsageMetrics {
        let total = event.tokens.displayTotal
        return UsageMetrics(
            freshInputTokens: event.tokens.input,
            cacheReadTokens: event.tokens.cacheRead,
            cacheWriteTokens: event.tokens.cacheWrite,
            outputTokens: event.tokens.output,
            reasoningTokens: event.tokens.reasoning,
            requestCount: total > 0 ? event.requestCountContribution : 0,
            requestCountKnown: total == 0 || event.requestCountKnown,
            estimatedUSD: event.costUSD ?? 0,
            costPartial: total > 0 && event.costUSD == nil
        )
    }

    private func resolveTasks(now: Date) -> [IslandTask] {
        var rows: [(messageID: String, sessionID: String, timeCreated: Int64, dataJSON: String)] = []
        if schema.level >= .v2 {
            rows = sqlite.queryRunningCandidatesV2(now: now, activeWindow: 300)
        }
        if rows.isEmpty && schema.level >= .v1 {
            rows = sqlite.queryRunningCandidatesV1(now: now, activeWindow: 300)
        }
        if rows.isEmpty { return [] }
        var results: [IslandTask] = []
        let bySession = Dictionary(grouping: rows, by: { $0.sessionID })
        for (sessionID, candidates) in bySession {
            guard let latest = candidates.max(by: { $0.timeCreated < $1.timeCreated }) else { continue }
            guard let decoded = OpenCodeMessageDecoder.decode(
                id: latest.messageID,
                sessionID: sessionID,
                title: "",
                timeCreatedMS: latest.timeCreated,
                dataJSON: latest.dataJSON
            ), decoded.timeCompleted == nil else { continue }

            let age = now.timeIntervalSince(decoded.timestamp)
            let activeWindow: TimeInterval = decoded.hasRunningTool ? 600 : 120
            guard age <= activeWindow else { continue }

            let title = TitleSanitizer.sanitize(trackedSessions[sessionID]?.title ?? sessionTitleFromDB(sessionID: sessionID))
            let confidence: TaskConfidence = decoded.hasRunningTool ? .inferred : .recent
            results.append(IslandTask(
                id: sessionID,
                title: title,
                startedAt: decoded.timestamp,
                lastActivityAt: decoded.timestamp,
                source: .opencode,
                confidence: confidence
            ))
        }
        return results
    }

    private func sessionTitleFromDB(sessionID: String) -> String {
        let cutoff = Int64((Date().timeIntervalSince1970 - 86400) * 1000)
        let sessions = sqlite.querySessionSummaries(since: cutoff)
        for s in sessions where s.id == sessionID {
            return s.title
        }
        return ""
    }

    private func emptySnapshot(now: Date, error: CollectorErrorCode) -> SourceSnapshot {
        SourceSnapshot(
            source: .opencode,
            rollingUsage: .empty(now: now),
            minuteUsage: [],
            hourSummary: .empty,
            tasks: [],
            health: [
                CollectorHealth(collector: .tokens, status: .error, checkedAt: now, errorCode: error)
            ]
        )
    }

    private func pruneEvents(now: Date) {
        let cutoff = now.addingTimeInterval(-maxEventAge)
        events.removeAll { $0.timestamp < cutoff }
    }
}
