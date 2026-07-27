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
        if ok {
            rebuildFull24h(now: Date())
        }
        return ok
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
        guard enabled, let _ = dbPath, schema.level >= .v2 else {
            return emptySnapshot(now: now)
        }
        reopenIfNeeded(now: now)
        incrementalCollect(now: now)
        pruneEvents(now: now)
        let (rolling, _) = aggregateRolling(now: now)
        let minutes = minuteSeries(now: now, minutes: 60)
        let summary = hourSummary(now: now, minutes: 60)
        let tasks = resolveTasks(now: now)
        let health: CollectorHealth
        if schema.level >= .v2 {
            health = CollectorHealth(
                collector: .tokens,
                status: .ok,
                checkedAt: now
            )
        } else {
            health = CollectorHealth(
                collector: .tokens,
                status: .error,
                checkedAt: now,
                errorCode: .schemaUnsupported
            )
        }
        return SourceSnapshot(
            source: .opencode,
            quota: nil,
            rollingUsage: rolling,
            minuteUsage: minutes,
            hourSummary: summary,
            tasks: tasks,
            health: [health]
        )
    }

    public func rebuildFull24h(now: Date) {
        let cutoff = Int64((now.timeIntervalSince1970 - maxEventAge) * 1000)
        let rows = sqlite.queryRecentAssistantMessages(since: cutoff, limit: 5000)
        var newEvents: [UsageEvent] = []
        var sessions: [String: (String, String)] = [:]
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
            let ts = decoded.timestamp.timeIntervalSince1970
            let ms = Int64(ts * 1000)
            if ms > cursor.lastTimeCreatedMS || (ms == cursor.lastTimeCreatedMS && decoded.id > cursor.lastMessageID) {
                cursor.lastTimeCreatedMS = ms
                cursor.lastMessageID = decoded.id
            }
        }
        events = newEvents
        trackedSessions = sessions
    }

    public func incrementalCollect(now: Date) {
        let rows = sqlite.queryIncrementalMessages(
            since: cursor.lastTimeCreatedMS,
            afterID: cursor.lastMessageID,
            limit: 2000
        )
        guard !rows.isEmpty else { return }
        for row in rows {
            guard let decoded = OpenCodeMessageDecoder.decode(
                id: row.id,
                sessionID: row.sessionID,
                title: "",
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
        var usd: Double = 0
        var partial = false
        for ev in events where ev.timestamp >= start && ev.timestamp <= now {
            input += ev.tokens.input
            output += ev.tokens.output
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
                totalTokens: input + output,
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

    private func resolveTasks(now: Date) -> [IslandTask] {
        let rows = sqlite.queryRunningCandidates(now: now, activeWindow: 120)
        var results: [IslandTask] = []
        let bySession = Dictionary(grouping: rows, by: { $0.sessionID })
        for (sessionID, candidates) in bySession {
            guard let latest = candidates.max(by: { $0.timeCreated < $1.timeCreated }) else { continue }
            guard let decoded = OpenCodeMessageDecoder.decode(
                id: latest.messageID,
                sessionID: sessionID,
                title: trackedSessions[sessionID]?.title ?? "",
                timeCreatedMS: latest.timeCreated,
                dataJSON: latest.dataJSON
            ), decoded.timeCompleted == nil else { continue }

            let age = now.timeIntervalSince(decoded.timestamp)
            let activeWindow: TimeInterval = decoded.hasRunningTool ? 600 : 120
            guard age <= activeWindow else { continue }

            let title = TitleSanitizer.sanitize(trackedSessions[sessionID]?.title ?? "")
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

    private func emptySnapshot(now: Date) -> SourceSnapshot {
        SourceSnapshot(
            source: .opencode,
            rollingUsage: .empty(now: now),
            minuteUsage: [],
            hourSummary: .empty,
            tasks: [],
            health: [
                CollectorHealth(
                    collector: .tokens,
                    status: .error,
                    checkedAt: now,
                    errorCode: .sourceUnavailable
                )
            ]
        )
    }

    private func pruneEvents(now: Date) {
        let cutoff = now.addingTimeInterval(-maxEventAge)
        events.removeAll { $0.timestamp < cutoff }
    }
}
