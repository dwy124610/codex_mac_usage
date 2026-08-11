import Foundation

public struct TokenEvent: Codable, Equatable, Sendable {
    public var timestamp: Date
    public var inputTokens: Int64
    public var cachedInputTokens: Int64
    public var cacheWriteInputTokens: Int64
    public var outputTokens: Int64
    public var model: String
    public var costUSD: Double
    public var costKnown: Bool
}

public final class TokensCollector: @unchecked Sendable {
    /// Primary quota account; secondary model limits (e.g. `codex_bengalfox`) must
    /// never override it, or the weekly percentage would show a fresh model's 0%.
    private static let primaryLimitID = "codex"

    private struct QuotaEvent: Codable {
        var capturedAt: Date
        var window: QuotaWindow
        var limitID: String = ""

        init(capturedAt: Date, window: QuotaWindow, limitID: String = "") {
            self.capturedAt = capturedAt
            self.window = window
            self.limitID = limitID
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            capturedAt = try container.decode(Date.self, forKey: .capturedAt)
            window = try container.decode(QuotaWindow.self, forKey: .window)
            limitID = try container.decodeIfPresent(String.self, forKey: .limitID) ?? ""
        }
    }

    private struct Counters: Codable, Equatable {
        var input: Int64 = 0
        var cached: Int64 = 0
        var cacheWrite: Int64 = 0
        var output: Int64 = 0
        var total: Int64 = 0
    }

    private struct FileState: Codable {
        var offset: UInt64 = 0
        var previous: Counters?
        var model: String = ""
        var generation: String = ""
        var bootstrapReplay = false
        var bootstrapSecond: Int64 = 0
        var bootstrapBoundary = false
        var legacyBootstrapDone = false
        /// Same-second `token_count` burst (Codex often backfills thousands of historical
        /// counters with one wall-clock timestamp when a subagent rollout opens).
        var burstSecond: Int64?
        var burstItems: [BurstItem] = []
    }

    private struct BurstItem: Codable {
        var delta: Counters
        var lastUsage: Counters?
        var timestamp: Date
        var model: String
    }

    /// ≥ this many token deltas in the same second ⇒ treat as history replay, not live usage.
    private let historyReplayBurstThreshold = 8

    private var fileStates: [String: FileState] = [:]
    private var events: [TokenEvent] = []
    private var quotaEvents: [QuotaWindowKind: QuotaEvent] = [:]
    private let maxLineBytes = 1_048_576
    private let indexURL: URL?
    public private(set) var loadedPersistentIndex = false

    private struct PersistedIndex: Codable {
        var version: Int
        var fileStates: [String: FileState]
        var events: [TokenEvent]
        var quotaEvents: [QuotaWindowKind: QuotaEvent]?
    }

    // Version 5: quota events carry limit_id so secondary model limits (Spark)
    // no longer overwrite the primary Codex account's weekly percentage.
    // Version 4: file identity uses inode only (not device:inode). APFS volume
    // remounts flipped the device id and split long-lived luna/sol sessions into
    // duplicate identities. Inode alone still survives sessions→archived moves.
    private static let tokenSemanticsVersion = 5

    public init(indexURL: URL? = nil) {
        self.indexURL = indexURL
        guard
            let indexURL,
            let data = try? Data(contentsOf: indexURL),
            let persisted = try? JSONDecoder().decode(PersistedIndex.self, from: data),
            persisted.version == Self.tokenSemanticsVersion
        else { return }
        fileStates = persisted.fileStates
        events = persisted.events
        quotaEvents = persisted.quotaEvents ?? [:]
        loadedPersistentIndex = true
    }

    public static func defaultIndexURL(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        home
            .appendingPathComponent("Library/Application Support/CodexIsland", isDirectory: true)
            .appendingPathComponent("token-index-v2.json")
    }

    public func saveIndex() throws {
        guard let indexURL else { return }
        let parent = indexURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(
            PersistedIndex(
                version: Self.tokenSemanticsVersion,
                fileStates: fileStates,
                events: events,
                quotaEvents: quotaEvents
            )
        )
        try data.write(to: indexURL, options: .atomic)
    }

    public func collect(codexHome: URL, now: Date = Date()) -> (RollingUsage, [MinuteUsagePoint], HourUsageSummary, CollectorHealth) {
        do {
            let files = try candidateFiles(codexHome: codexHome, now: now)
            for file in files {
                try ingest(file: file, now: now)
            }
            try saveIndex()
            let usage = aggregate(now: now)
            let minutes = minuteSeries(now: now, minutes: 60)
            let summary = hourSummary(now: now, minutes: 60)
            return (
                usage,
                minutes,
                summary,
                CollectorHealth(collector: .tokens, status: .ok, checkedAt: now)
            )
        } catch {
            return (
                .empty(now: now),
                [],
                .empty,
                CollectorHealth(
                    collector: .tokens,
                    status: .error,
                    checkedAt: now,
                    errorCode: .sourceUnavailable
                )
            )
        }
    }

    /// Test helper: parse JSONL bytes as a single synthetic file.
    public func ingestJSONL(data: Data, path: String = "fixture.jsonl", now: Date = Date()) throws {
        let identity = "fixture:\(path)"
        var state = fileStates[identity] ?? FileState()
        let text = String(decoding: data, as: UTF8.self)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        for line in lines {
            let lineData = Data(line.utf8)
            if lineData.count > maxLineBytes { continue }
            processLine(lineData, state: &state, now: now)
        }
        flushBurst(state: &state, now: now)
        state.offset = UInt64(data.count)
        fileStates[identity] = state
        pruneEvents(now: now)
    }

    public func aggregate(now: Date) -> RollingUsage {
        pruneEvents(now: now)
        let start = now.addingTimeInterval(-24 * 3600)
        var input: Int64 = 0
        var cached: Int64 = 0
        var output: Int64 = 0
        var usd: Double = 0
        var partial = false
        for event in events where event.timestamp >= start && event.timestamp <= now {
            input += event.inputTokens
            cached += event.cachedInputTokens
            output += event.outputTokens
            if event.costKnown {
                usd += event.costUSD
            } else {
                partial = true
            }
        }
        return RollingUsage(
            windowStart: start,
            windowEnd: now,
            inputTokens: input,
            cachedInputTokens: cached,
            outputTokens: output,
            totalTokens: input + output,
            estimatedUSD: usd,
            costPartial: partial
        )
    }

    public func latestQuota(
        now: Date = Date()
    ) -> (QuotaSnapshot?, CollectorHealth?) {
        let current = quotaEvents.values
            .filter {
                $0.capturedAt <= now
                    && ($0.window.resetsAt.map { $0 > now } ?? false)
            }
            .sorted { $0.window.kind.rawValue < $1.window.kind.rawValue }
        guard current.contains(where: { $0.window.kind == .weekly }) else {
            return (nil, nil)
        }
        let newestCapture = current.map(\.capturedAt).max() ?? .distantPast
        let isFresh = now.timeIntervalSince(newestCapture) <= 15 * 60
        return (
            QuotaSnapshot(windows: current.map(\.window)),
            CollectorHealth(
                collector: .quota,
                status: isFresh ? .ok : .error,
                checkedAt: now,
                errorCode: isFresh ? nil : .sourceUnavailable
            )
        )
    }

    public func statistics(
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> SourceUsageStatistics {
        pruneEvents(now: now)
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

    /// Group Codex usage by model (sol / luna / terra / other) for overview rows.
    public func modelStatistics(
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [ModelUsageBreakdown] {
        pruneEvents(now: now)
        let todayStart = calendar.startOfDay(for: now)
        let hourStart = now.addingTimeInterval(-3600)
        let dayStart = now.addingTimeInterval(-24 * 3600)

        var byKey: [String: (modelID: String, today: UsageMetrics, hour: UsageMetrics, day: UsageMetrics)] = [:]

        for event in events {
            let key = shortModelKey(event.model)
            let modelID = canonicalModelID(event.model)
            var bucket = byKey[key] ?? (modelID, UsageMetrics(), UsageMetrics(), UsageMetrics())
            if bucket.modelID.isEmpty || bucket.modelID == "other" {
                bucket.modelID = modelID
            }
            let m = metrics(for: event)
            if event.timestamp >= todayStart && event.timestamp <= now {
                bucket.today = bucket.today + m
            }
            if event.timestamp >= hourStart && event.timestamp <= now {
                bucket.hour = bucket.hour + m
            }
            if event.timestamp >= dayStart && event.timestamp <= now {
                bucket.day = bucket.day + m
            }
            byKey[key] = bucket
        }

        return byKey
            .filter { $0.value.day.totalTokens > 0 || $0.value.today.totalTokens > 0 || $0.value.hour.totalTokens > 0 }
            .map { key, value in
                ModelUsageBreakdown(
                    modelKey: key,
                    modelID: value.modelID,
                    today: value.today,
                    lastHour: value.hour,
                    last24Hours: value.day
                )
            }
            .sorted {
                if $0.today.totalTokens != $1.today.totalTokens {
                    return $0.today.totalTokens > $1.today.totalTokens
                }
                if $0.last24Hours.totalTokens != $1.last24Hours.totalTokens {
                    return $0.last24Hours.totalTokens > $1.last24Hours.totalTokens
                }
                return $0.modelKey < $1.modelKey
            }
    }

    /// Bucket events into consecutive minute points (zeros filled) for the last `minutes` minutes.
    public func minuteSeries(now: Date = Date(), minutes: Int = 60) -> [MinuteUsagePoint] {
        pruneEvents(now: now)
        let calendar = Calendar.current
        let endMinute = calendar.dateInterval(of: .minute, for: now)?.start ?? now
        guard let startMinute = calendar.date(byAdding: .minute, value: -(minutes - 1), to: endMinute) else {
            return []
        }

        var buckets: [Date: (tokens: Int64, usd: Double, partial: Bool)] = [:]
        for event in events where event.timestamp >= startMinute && event.timestamp <= now {
            let minute = calendar.dateInterval(of: .minute, for: event.timestamp)?.start ?? event.timestamp
            var current = buckets[minute] ?? (0, 0, false)
            current.tokens += event.inputTokens + event.outputTokens
            if event.costKnown {
                current.usd += event.costUSD
            } else {
                current.partial = true
            }
            buckets[minute] = current
        }

        var points: [MinuteUsagePoint] = []
        points.reserveCapacity(minutes)
        var cursor = startMinute
        for _ in 0 ..< minutes {
            let bucket = buckets[cursor] ?? (0, 0, false)
            points.append(
                MinuteUsagePoint(
                    minuteStart: cursor,
                    totalTokens: bucket.tokens,
                    estimatedUSD: bucket.usd,
                    costPartial: bucket.partial
                )
            )
            guard let next = calendar.date(byAdding: .minute, value: 1, to: cursor) else { break }
            cursor = next
        }
        return points
    }

    /// Roll up the last `minutes` for chart caption (tokens, USD, model mix).
    public func hourSummary(now: Date = Date(), minutes: Int = 60) -> HourUsageSummary {
        pruneEvents(now: now)
        let calendar = Calendar.current
        let endMinute = calendar.dateInterval(of: .minute, for: now)?.start ?? now
        let start = calendar.date(
            byAdding: .minute,
            value: -(minutes - 1),
            to: endMinute
        ) ?? endMinute
        var tokens: Int64 = 0
        var usd: Double = 0
        var partial = false
        var byModel: [String: Int64] = [:]

        for event in events where event.timestamp >= start && event.timestamp <= now {
            let delta = event.inputTokens + event.outputTokens
            tokens += delta
            let key = shortModelKey(event.model)
            byModel[key, default: 0] += delta
            if event.costKnown {
                usd += event.costUSD
            } else if delta > 0 {
                partial = true
            }
        }

        let shares: [ModelShare]
        if tokens <= 0 {
            shares = []
        } else {
            let ranked = byModel.sorted {
                if $0.value == $1.value {
                    return $0.key < $1.key
                }
                return $0.value > $1.value
            }
            var result: [ModelShare] = []
            var namedTokens: Int64 = 0
            for (index, item) in ranked.enumerated() {
                if index >= 3 {
                    let remaining = tokens - namedTokens
                    if remaining > 0 {
                        result.append(
                            ModelShare(
                                model: "其他",
                                percent: Double(remaining) * 100 / Double(tokens)
                            )
                        )
                    }
                    break
                }
                let pct = Double(item.value) * 100 / Double(tokens)
                namedTokens += item.value
                result.append(ModelShare(model: item.key, percent: pct))
            }
            shares = result
        }

        return HourUsageSummary(
            totalTokens: tokens,
            estimatedUSD: usd,
            costPartial: partial,
            modelShares: shares
        )
    }

    private func candidateFiles(codexHome: URL, now: Date) throws -> [URL] {
        let fm = FileManager.default
        let cutoff = now.addingTimeInterval(-25 * 3600)
        var results: [(url: URL, modified: Date)] = []
        for root in [
            codexHome.appendingPathComponent("sessions"),
            codexHome.appendingPathComponent("archived_sessions"),
        ] {
            if let en = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey]
            ) {
                for case let url as URL in en where url.pathExtension == "jsonl" {
                    let values = try? url.resourceValues(
                        forKeys: [.contentModificationDateKey, .isRegularFileKey]
                    )
                    if values?.isRegularFile == true,
                       let modified = values?.contentModificationDate,
                       modified >= cutoff {
                        results.append((url, modified))
                    }
                }
            }
        }
        results.sort {
            if $0.modified == $1.modified {
                return $0.url.path < $1.url.path
            }
            return $0.modified > $1.modified
        }
        return results.prefix(512).map(\.url)
    }

    private func ingest(file: URL, now: Date) throws {
        let identity = try fileIdentity(file)
        var state = fileStates[identity] ?? FileState()
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        if state.offset > size {
            state = FileState()
        }
        // Long-lived sessions often only emit turn_context occasionally. After
        // restart we resume mid-file — recover the last known model so luna/sol
        // token_count lines without a model field are not dumped into "other".
        if state.model.isEmpty, state.offset > 0 {
            if let recovered = recoverModel(file: file, before: state.offset) {
                state.model = recovered
            }
        }
        let (lines, newOffset) = try LineReader.readNewLines(file: file, startOffset: state.offset)
        for line in lines {
            processLine(line, state: &state, now: now)
        }
        flushBurst(state: &state, now: now)
        state.offset = newOffset
        fileStates[identity] = state
        pruneEvents(now: now)
    }

    private func fileIdentity(_ file: URL) throws -> String {
        // Inode-only: survives sessions → archived_sessions moves (same inode),
        // and avoids the APFS device-id flip that previously created
        // `16777232:inode` + `16777233:inode` for the same long-lived file.
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        if let inode = attrs[.systemFileNumber] as? NSNumber {
            return "inode:\(inode.uint64Value)"
        }
        return "path:\(file.resolvingSymlinksInPath().standardizedFileURL.path)"
    }

    /// Scan the last ~512KB before `offset` for the most recent turn_context model.
    private func recoverModel(file: URL, before offset: UInt64) -> String? {
        let window: UInt64 = 512 * 1024
        let start = offset > window ? offset - window : 0
        guard
            let handle = try? FileHandle(forReadingFrom: file)
        else { return nil }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: start)
            let length = Int(offset - start)
            guard length > 0 else { return nil }
            let data = handle.readData(ofLength: length)
            let text = String(decoding: data, as: UTF8.self)
            var lastModel: String?
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                guard
                    let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                    (obj["type"] as? String) == "turn_context",
                    let payload = obj["payload"] as? [String: Any],
                    let model = payload["model"] as? String,
                    !model.isEmpty
                else { continue }
                lastModel = alias(model)
            }
            return lastModel
        } catch {
            return nil
        }
    }

    private func processLine(_ line: Data, state: inout FileState, now: Date) {
        guard
            let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
            let type = obj["type"] as? String
        else { return }

        if let gen = obj["source_generation"] as? String ?? (obj["payload"] as? [String: Any])?["source_generation"] as? String {
            if !gen.isEmpty, gen != state.generation {
                flushBurst(state: &state, now: now)
                state.generation = gen
                state.previous = nil
                // Keep model: subagent / generation switches often omit a fresh
                // turn_context model field, which previously dumped usage into "other".
            }
        }

        if type == "session_meta" {
            if let payload = obj["payload"] as? [String: Any],
               isForkedSession(payload) {
                state.bootstrapReplay = true
                if let timestamp = ISO8601Parsing.date(from: (obj["timestamp"] as? String) ?? "") {
                    state.bootstrapSecond = Int64(timestamp.timeIntervalSince1970.rounded(.down))
                }
            }
            return
        }

        if type == "turn_context" {
            if let payload = obj["payload"] as? [String: Any],
               let model = payload["model"] as? String,
               !model.isEmpty {
                state.model = alias(model)
            }
            return
        }

        if type == "event_msg",
           let payload = obj["payload"] as? [String: Any],
           (payload["type"] as? String) == "token_count",
           let timestamp = ISO8601Parsing.date(from: (obj["timestamp"] as? String) ?? "") {
            ingestQuota(payload: payload, timestamp: timestamp)
        }

        if type == "event_msg",
           let payload = obj["payload"] as? [String: Any],
           (payload["type"] as? String) == "thread_settings_applied" {
            if state.bootstrapReplay {
                // Copied parent/subagent history can contain its own settings markers.
                // Wait until records leave the file's bootstrap second before emitting.
                state.bootstrapBoundary = true
            } else {
                state.legacyBootstrapDone = true
                state.burstSecond = nil
                state.burstItems = []
            }
            return
        }

        guard type == "event_msg",
              let payload = obj["payload"] as? [String: Any],
              (payload["type"] as? String) == "token_count",
              let timestamp = ISO8601Parsing.date(from: (obj["timestamp"] as? String) ?? "")
        else { return }

        if state.bootstrapReplay,
           state.bootstrapBoundary,
           Int64(timestamp.timeIntervalSince1970.rounded(.down)) > state.bootstrapSecond {
            state.bootstrapReplay = false
            state.bootstrapBoundary = false
            state.legacyBootstrapDone = true
            state.burstSecond = nil
            state.burstItems = []
        }

        if let model = payload["model"] as? String, !model.isEmpty {
            state.model = alias(model)
        }

        let info = payload["info"] as? [String: Any]
        let totalDict = (info?["total_token_usage"] as? [String: Any])
            ?? (payload["total_token_usage"] as? [String: Any])
        let lastDict = (info?["last_token_usage"] as? [String: Any])
            ?? (payload["last_token_usage"] as? [String: Any])
        let lastUsage = lastDict.flatMap(parseCounters)

        if let totalDict, let total = parseCounters(totalDict) {
            if let previous = state.previous {
                if total == previous {
                    return
                }
                if total.input >= previous.input,
                   total.cached >= previous.cached,
                   total.cacheWrite >= previous.cacheWrite,
                   total.output >= previous.output,
                   total.total >= previous.total {
                    let delta = Counters(
                        input: total.input - previous.input,
                        cached: total.cached - previous.cached,
                        cacheWrite: total.cacheWrite - previous.cacheWrite,
                        output: total.output - previous.output,
                        total: total.total - previous.total
                    )
                    state.previous = total
                    if !state.bootstrapReplay {
                        enqueueDelta(
                            delta,
                            lastUsage: lastUsage,
                            model: state.model,
                            timestamp: timestamp,
                            state: &state,
                            now: now
                        )
                    }
                } else {
                    // Compaction / reset: count only the current turn when available.
                    flushBurst(state: &state, now: now)
                    state.previous = total
                    if !state.bootstrapReplay, let lastUsage {
                        enqueueDelta(
                            lastUsage,
                            lastUsage: lastUsage,
                            model: state.model,
                            timestamp: timestamp,
                            state: &state,
                            now: now
                        )
                    }
                }
            } else {
                // Establish the cumulative baseline, but count the current turn when provided.
                flushBurst(state: &state, now: now)
                state.previous = total
                if !state.bootstrapReplay, let lastUsage {
                    enqueueDelta(
                        lastUsage,
                        lastUsage: lastUsage,
                        model: state.model,
                        timestamp: timestamp,
                        state: &state,
                        now: now
                    )
                }
            }
            return
        }

        // Absolute last_token_usage when cumulative totals are absent.
        if !state.bootstrapReplay,
           let last = lastUsage {
            enqueueDelta(
                last,
                lastUsage: last,
                model: state.model,
                timestamp: timestamp,
                state: &state,
                now: now
            )
        }
    }

    private func ingestQuota(payload: [String: Any], timestamp: Date) {
        guard let limits = payload["rate_limits"] as? [String: Any] else { return }
        let limitID = (limits["limit_id"] as? String) ?? ""
        for key in ["primary", "secondary"] {
            guard
                let raw = limits[key] as? [String: Any],
                let minutes = intValue(raw["window_minutes"]),
                let kind = quotaKind(windowMinutes: minutes),
                let percent = doubleValue(raw["used_percent"]),
                percent >= 0,
                percent <= 100,
                let resetSeconds = doubleValue(raw["resets_at"])
            else { continue }

            if let previous = quotaEvents[kind] {
                let incomingIsPrimary = limitID == Self.primaryLimitID
                let previousIsPrimary = previous.limitID == Self.primaryLimitID
                // A secondary model limit (e.g. Spark) must not clobber the primary
                // Codex account's quota, even when its event is newer.
                if previousIsPrimary, !incomingIsPrimary { continue }
                if !incomingIsPrimary, previous.capturedAt >= timestamp { continue }
            }
            quotaEvents[kind] = QuotaEvent(
                capturedAt: timestamp,
                window: QuotaWindow(
                    kind: kind,
                    usedPercent: percent,
                    resetsAt: Date(timeIntervalSince1970: resetSeconds)
                ),
                limitID: limitID
            )
        }
    }

    private func quotaKind(windowMinutes: Int) -> QuotaWindowKind? {
        switch windowMinutes {
        case 300:
            return .fiveHour
        case 10_080:
            return .weekly
        default:
            return nil
        }
    }

    private func intValue(_ raw: Any?) -> Int? {
        switch raw {
        case let value as Int:
            return value
        case let value as NSNumber:
            return value.intValue
        case let value as String:
            return Int(value)
        default:
            return nil
        }
    }

    private func doubleValue(_ raw: Any?) -> Double? {
        switch raw {
        case let value as Double:
            return value
        case let value as Int:
            return Double(value)
        case let value as NSNumber:
            return value.doubleValue
        case let value as String:
            return Double(value)
        default:
            return nil
        }
    }

    private func enqueueDelta(
        _ delta: Counters,
        lastUsage: Counters?,
        model: String,
        timestamp: Date,
        state: inout FileState,
        now: Date
    ) {
        if state.legacyBootstrapDone {
            appendEvent(from: delta, model: model, timestamp: timestamp, now: now)
            return
        }
        let second = Int64(timestamp.timeIntervalSince1970.rounded(.down))
        if let burstSecond = state.burstSecond, burstSecond != second {
            flushBurst(state: &state, now: now)
            appendEvent(from: delta, model: model, timestamp: timestamp, now: now)
            return
        }
        if state.burstSecond == nil {
            state.burstSecond = second
        }
        state.burstItems.append(
            BurstItem(delta: delta, lastUsage: lastUsage, timestamp: timestamp, model: model)
        )
    }

    private func flushBurst(state: inout FileState, now: Date) {
        let items = state.burstItems
        state.burstSecond = nil
        state.burstItems = []
        guard !items.isEmpty else { return }
        state.legacyBootstrapDone = true

        if items.count < historyReplayBurstThreshold {
            for item in items {
                appendEvent(from: item.delta, model: item.model, timestamp: item.timestamp, now: now)
            }
            return
        }
        // Legacy bootstrap replay: all copied parent-history counters are baseline only.
    }

    private func isForkedSession(_ payload: [String: Any]) -> Bool {
        if let forked = payload["forked_from_id"] as? String,
           !forked.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        guard let source = payload["source"] as? [String: Any] else {
            return false
        }
        return source["subagent"] != nil
    }

    private func appendEvent(from counters: Counters, model: String, timestamp: Date, now: Date) {
        let start = now.addingTimeInterval(-24 * 3600)
        guard timestamp >= start.addingTimeInterval(-3600) else { return } // keep a little slack while scanning
        let priced = price(counters: counters, model: model)
        events.append(
            TokenEvent(
                timestamp: timestamp,
                inputTokens: counters.input,
                cachedInputTokens: counters.cached,
                cacheWriteInputTokens: counters.cacheWrite,
                outputTokens: counters.output,
                model: model,
                costUSD: priced.usd,
                costKnown: priced.known
            )
        )
    }

    private func pruneEvents(now: Date) {
        let start = now.addingTimeInterval(-25 * 3600)
        events.removeAll { $0.timestamp < start }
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

    private func metrics(for event: TokenEvent) -> UsageMetrics {
        let fresh = event.inputTokens
            - event.cachedInputTokens
            - event.cacheWriteInputTokens
        let total = event.inputTokens + event.outputTokens
        return UsageMetrics(
            freshInputTokens: fresh,
            cacheReadTokens: event.cachedInputTokens,
            cacheWriteTokens: event.cacheWriteInputTokens,
            outputTokens: event.outputTokens,
            requestCount: total > 0 ? 1 : 0,
            estimatedUSD: event.costKnown ? event.costUSD : 0,
            costPartial: total > 0 && !event.costKnown
        )
    }

    private func parseCounters(_ dict: [String: Any]) -> Counters? {
        func int64(_ key: String) -> Int64? {
            if let v = dict[key] as? Int64 { return v }
            if let v = dict[key] as? Int { return Int64(v) }
            if let v = dict[key] as? Double { return Int64(v) }
            if let v = dict[key] as? NSNumber { return v.int64Value }
            return 0
        }
        guard
            let input = int64("input_tokens"),
            let cached = int64("cached_input_tokens"),
            let cacheWrite = int64("cache_write_input_tokens"),
            let output = int64("output_tokens"),
            let total = int64("total_tokens"),
            input >= 0, cached >= 0, cacheWrite >= 0, output >= 0, total >= 0,
            cached <= input,
            cacheWrite <= input - cached,
            total == 0 || total == input + output
        else { return nil }
        return Counters(input: input, cached: cached, cacheWrite: cacheWrite, output: output, total: total)
    }

    private func alias(_ model: String) -> String {
        let lower = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty { return "" }
        if lower == "gpt-5.6" || lower == "gpt-5.6-sol" { return "gpt-5.6-sol" }
        if lower.contains("luna") { return "gpt-5.6-luna" }
        if lower.contains("terra") { return "gpt-5.6-terra" }
        if lower.contains("sol") { return "gpt-5.6-sol" }
        return lower
    }

    private func canonicalModelID(_ model: String) -> String {
        let aliased = alias(model)
        return aliased.isEmpty ? "other" : aliased
    }

    private func shortModelKey(_ model: String) -> String {
        switch canonicalModelID(model) {
        case "gpt-5.6-sol":
            return "sol"
        case "gpt-5.6-terra":
            return "terra"
        case "gpt-5.6-luna":
            return "luna"
        default:
            return "other"
        }
    }

    private func price(counters: Counters, model: String) -> (usd: Double, known: Bool) {
        struct Rate { var input: Double; var cached: Double; var output: Double }
        let rates: [String: Rate] = [
            "gpt-5.6-sol": Rate(input: 5, cached: 0.5, output: 30),
            "gpt-5.6-terra": Rate(input: 2.5, cached: 0.25, output: 15),
            "gpt-5.6-luna": Rate(input: 1, cached: 0.1, output: 6),
        ]
        guard var rate = rates[model] else { return (0, false) }
        if counters.input > 272_000 {
            rate.input *= 2
            rate.cached *= 2
            rate.output *= 1.5
        }
        let uncached = Double(counters.input - counters.cached - counters.cacheWrite)
        let usd =
            (uncached * rate.input
                + Double(counters.cached) * rate.cached
                + Double(counters.cacheWrite) * 1.25 * rate.input
                + Double(counters.output) * rate.output) / 1_000_000
        return (usd, true)
    }
}
