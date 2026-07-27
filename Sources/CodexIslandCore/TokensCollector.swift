import Foundation

public struct TokenEvent: Equatable, Sendable {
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
    private struct Counters: Equatable {
        var input: Int64 = 0
        var cached: Int64 = 0
        var cacheWrite: Int64 = 0
        var output: Int64 = 0
        var total: Int64 = 0
    }

    private struct FileState {
        var offset: UInt64 = 0
        var previous: Counters?
        var model: String = ""
        var generation: String = ""
        /// Same-second `token_count` burst (Codex often backfills thousands of historical
        /// counters with one wall-clock timestamp when a subagent rollout opens).
        var burstSecond: Int64?
        var burstItems: [BurstItem] = []
    }

    private struct BurstItem {
        var delta: Counters
        var lastUsage: Counters?
        var timestamp: Date
        var model: String
    }

    /// ≥ this many token deltas in the same second ⇒ treat as history replay, not live usage.
    private let historyReplayBurstThreshold = 8

    private var fileStates: [String: FileState] = [:]
    private var events: [TokenEvent] = []
    private let maxLineBytes = 1_048_576

    public init() {}

    public func collect(codexHome: URL, now: Date = Date()) -> (RollingUsage, [MinuteUsagePoint], HourUsageSummary, CollectorHealth) {
        do {
            let files = try candidateFiles(codexHome: codexHome, now: now)
            for file in files {
                try ingest(file: file, now: now)
            }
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
        var state = fileStates[path] ?? FileState()
        let text = String(decoding: data, as: UTF8.self)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        for line in lines {
            let lineData = Data(line.utf8)
            if lineData.count > maxLineBytes { continue }
            processLine(lineData, state: &state, now: now)
        }
        flushBurst(state: &state, now: now)
        state.offset = UInt64(data.count)
        fileStates[path] = state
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
        let start = now.addingTimeInterval(-TimeInterval(minutes) * 60)
        var tokens: Int64 = 0
        var usd: Double = 0
        var partial = false
        var byModel: [String: Int64] = [:]

        for event in events where event.timestamp >= start && event.timestamp <= now {
            let delta = event.inputTokens + event.outputTokens
            tokens += delta
            let key = event.model.isEmpty ? "unknown" : event.model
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
            let ranked = byModel.sorted { $0.value > $1.value }
            var result: [ModelShare] = []
            var accounted = 0.0
            for (index, item) in ranked.enumerated() {
                if index >= 2 {
                    let rest = max(0, 100 - accounted)
                    if rest >= 1 {
                        result.append(ModelShare(model: "其他", percent: rest))
                    }
                    break
                }
                let pct = Double(item.value) * 100 / Double(tokens)
                accounted += pct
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
        var results: [URL] = []
        let calendar = Calendar.current
        let sessions = codexHome.appendingPathComponent("sessions")
        for dayOffset in 0 ..< 3 {
            guard let day = calendar.date(byAdding: .day, value: -dayOffset, to: now) else { continue }
            let y = calendar.component(.year, from: day)
            let m = calendar.component(.month, from: day)
            let d = calendar.component(.day, from: day)
            let dir = sessions
                .appendingPathComponent(String(format: "%04d", y))
                .appendingPathComponent(String(format: "%02d", m))
                .appendingPathComponent(String(format: "%02d", d))
            if let en = fm.enumerator(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) {
                for case let url as URL in en where url.pathExtension == "jsonl" {
                    results.append(url)
                }
            }
        }
        let archived = codexHome.appendingPathComponent("archived_sessions")
        if let en = fm.enumerator(at: archived, includingPropertiesForKeys: [.contentModificationDateKey]) {
            let cutoff = now.addingTimeInterval(-26 * 3600)
            for case let url as URL in en where url.pathExtension == "jsonl" {
                let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
                if let mtime = values?.contentModificationDate, mtime >= cutoff {
                    results.append(url)
                }
            }
        }
        return results
    }

    private func ingest(file: URL, now: Date) throws {
        let path = file.path
        var state = fileStates[path] ?? FileState()
        let attrs = try FileManager.default.attributesOfItem(atPath: path)
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        if state.offset > size {
            state = FileState()
        }
        let (lines, newOffset) = try LineReader.readNewLines(file: file, startOffset: state.offset)
        for line in lines {
            processLine(line, state: &state, now: now)
        }
        flushBurst(state: &state, now: now)
        state.offset = newOffset
        fileStates[path] = state
        pruneEvents(now: now)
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
                state.model = ""
            }
        }

        if type == "turn_context" {
            if let payload = obj["payload"] as? [String: Any],
               let model = payload["model"] as? String,
               !model.isEmpty {
                state.model = alias(model)
            }
            return
        }

        guard type == "event_msg",
              let payload = obj["payload"] as? [String: Any],
              (payload["type"] as? String) == "token_count",
              let timestamp = ISO8601Parsing.date(from: (obj["timestamp"] as? String) ?? "")
        else { return }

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
                    enqueueDelta(
                        delta,
                        lastUsage: lastUsage,
                        model: state.model,
                        timestamp: timestamp,
                        state: &state,
                        now: now
                    )
                    state.previous = total
                } else {
                    // Compaction / reset: re-baseline without emitting a full cumulative spike.
                    flushBurst(state: &state, now: now)
                    state.previous = total
                }
            } else {
                // Establish baseline without attributing pre-window cumulative to the rolling sum.
                flushBurst(state: &state, now: now)
                state.previous = total
            }
            return
        }

        // Absolute last_token_usage only when cumulative totals are absent.
        if state.previous == nil,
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

    private func enqueueDelta(
        _ delta: Counters,
        lastUsage: Counters?,
        model: String,
        timestamp: Date,
        state: inout FileState,
        now: Date
    ) {
        let second = Int64(timestamp.timeIntervalSince1970.rounded(.down))
        if let burstSecond = state.burstSecond, burstSecond != second {
            flushBurst(state: &state, now: now)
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

        if items.count < historyReplayBurstThreshold {
            for item in items {
                appendEvent(from: item.delta, model: item.model, timestamp: item.timestamp, now: now)
            }
            return
        }

        // History replay: thousands of counters share one timestamp. Keep only the final
        // turn's last_token_usage so the chart does not attribute the whole cumulative climb
        // to a single wall-clock minute.
        if let last = items.last?.lastUsage {
            let item = items.last!
            appendEvent(from: last, model: item.model, timestamp: item.timestamp, now: now)
        }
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
        let start = now.addingTimeInterval(-24 * 3600)
        events.removeAll { $0.timestamp < start }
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
        model == "gpt-5.6" ? "gpt-5.6-sol" : model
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
