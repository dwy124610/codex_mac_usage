import Foundation
import CodexIslandCore

@main
struct CodexIslandSmoke {
    static func main() throws {
        var failures = 0
        failures += runQuotaTests()
        failures += runTokenTests()
        failures += runTaskTests()
        failures += runLiveSmoke()
        if failures > 0 {
            fputs("FAILED: \(failures) assertion(s)\n", stderr)
            exit(1)
        }
        print("PASS: all smoke checks")
    }

    static func check(_ condition: @autoclosure () -> Bool, _ message: String) -> Int {
        if condition() { return 0 }
        fputs("✗ \(message)\n", stderr)
        return 1
    }

    static func runQuotaTests() -> Int {
        var n = 0
        let now = ISO8601Parsing.date(from: "2026-07-27T12:00:00Z")!
        let json = """
        {"version":1,"preferredAccountKey":"fixture-account","accounts":{"fixture-account":[{"name":"session","windowMinutes":300,"entries":[{"capturedAt":"2026-07-27T11:59:00Z","resetsAt":"2026-07-27T16:00:00Z","usedPercent":23}]},{"name":"weekly","windowMinutes":10080,"entries":[{"capturedAt":"2026-07-27T11:58:00Z","resetsAt":"2026-08-02T12:00:00Z","usedPercent":41}]}]}}
        """
        let (snap, health) = QuotaCollector.parse(data: Data(json.utf8), now: now)
        n += check(health.status == .ok, "quota health ok")
        n += check(snap.percent(for: .fiveHour) == 23, "five_hour percent")
        n += check(snap.percent(for: .weekly) == 41, "weekly percent")
        n += check(snap.resetsAt(for: .weekly) != nil, "weekly resetsAt present")

        let stale = """
        {"version":1,"preferredAccountKey":"a","accounts":{"a":[{"name":"weekly","windowMinutes":10080,"entries":[{"capturedAt":"2026-07-27T11:00:00Z","resetsAt":"2026-08-02T12:00:00Z","usedPercent":10}]}]}}
        """
        let (snap2, health2) = QuotaCollector.parse(data: Data(stale.utf8), now: now)
        n += check(snap2.windows.isEmpty, "stale windows dropped")
        n += check(health2.errorCode == .sourceUnavailable, "stale health code")
        print("quota fixtures ok")
        return n
    }

    static func runTokenTests() -> Int {
        var n = 0
        let now = ISO8601Parsing.date(from: "2026-07-27T10:00:00Z")!
        let jsonl = """
        {"timestamp":"2026-07-27T09:00:00Z","type":"turn_context","payload":{"model":"gpt-5.6"}}
        {"timestamp":"2026-07-27T09:01:00Z","type":"event_msg","payload":{"type":"token_count","model":"","last_token_usage":{"input_tokens":60,"cached_input_tokens":20,"cache_write_input_tokens":10,"output_tokens":15,"total_tokens":75},"total_token_usage":{"input_tokens":100,"cached_input_tokens":40,"cache_write_input_tokens":10,"output_tokens":25,"total_tokens":125}}}
        {"timestamp":"2026-07-27T09:02:00Z","type":"event_msg","payload":{"type":"token_count","model":"gpt-5.6-terra","last_token_usage":{"input_tokens":10,"cached_input_tokens":5,"output_tokens":2,"total_tokens":12},"total_token_usage":{"input_tokens":100,"cached_input_tokens":40,"cache_write_input_tokens":10,"output_tokens":25,"total_tokens":125}}}
        {"timestamp":"2026-07-27T09:03:00Z","type":"event_msg","payload":{"type":"token_count","model":"gpt-5.6-terra","last_token_usage":{"input_tokens":60,"cached_input_tokens":20,"cache_write_input_tokens":5,"output_tokens":15,"total_tokens":75},"total_token_usage":{"input_tokens":160,"cached_input_tokens":60,"cache_write_input_tokens":15,"output_tokens":40,"total_tokens":200}}}
        """
        let collector = TokensCollector()
        do {
            try collector.ingestJSONL(data: Data(jsonl.utf8), now: now)
        } catch {
            return check(false, "token ingest \(error)")
        }
        let usage = collector.aggregate(now: now)
        n += check(usage.inputTokens == 60, "input tokens \(usage.inputTokens)")
        n += check(usage.cachedInputTokens == 20, "cached tokens")
        n += check(usage.outputTokens == 15, "output tokens")
        n += check(usage.totalTokens == 75, "total tokens")
        n += check(abs(usage.estimatedUSD - 0.000333125) < 0.0000001, "usd \(usage.estimatedUSD)")
        n += check(!usage.costPartial, "cost partial")

        // Minute bucket: delta lands at 09:03 → one non-zero minute when series ends at 10:00.
        let series = collector.minuteSeries(now: now, minutes: 60)
        n += check(series.count == 60, "minute series length \(series.count)")
        let active = series.filter { $0.totalTokens > 0 }
        n += check(active.count == 1, "active minutes \(active.count)")
        n += check(active.first?.totalTokens == 75, "minute tokens \(active.first?.totalTokens ?? -1)")

        // Same-second history replay: many cumulative climbs must not explode one minute bucket.
        let replay = TokensCollector()
        var replayLines = ["{\"timestamp\":\"2026-07-27T09:10:00Z\",\"type\":\"turn_context\",\"payload\":{\"model\":\"gpt-5.6-sol\"}}"]
        for i in 0 ..< 20 {
            let input = (i + 1) * 100_000
            let lastIn = 100_000
            let lastOut = 50
            replayLines.append(
                "{\"timestamp\":\"2026-07-27T09:10:00.1\(String(format: "%02d", i))Z\",\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\",\"last_token_usage\":{\"input_tokens\":\(lastIn),\"cached_input_tokens\":0,\"cache_write_input_tokens\":0,\"output_tokens\":\(lastOut),\"total_tokens\":\(lastIn + lastOut)},\"total_token_usage\":{\"input_tokens\":\(input),\"cached_input_tokens\":0,\"cache_write_input_tokens\":0,\"output_tokens\":\((i + 1) * 50),\"total_tokens\":\(input + (i + 1) * 50)}}}"
            )
        }
        do {
            try replay.ingestJSONL(data: Data(replayLines.joined(separator: "\n").utf8), path: "replay.jsonl", now: now)
        } catch {
            return check(false, "replay ingest \(error)")
        }
        let replayUsage = replay.aggregate(now: now)
        n += check(replayUsage.totalTokens == 100_050, "replay collapsed to last turn \(replayUsage.totalTokens)")
        print("token fixtures ok")
        return n
    }

    static func runTaskTests() -> Int {
        var n = 0
        let now = ISO8601Parsing.date(from: "2026-07-27T12:00:00Z")!
        let json = """
        [{"id":"fixture-session","provider":"codex","state":"active","sessionName":"Build island","startedAt":"2026-07-27T11:59:30Z","lastActivityAt":"2026-07-27T11:59:50Z","pid":42},{"id":"stale","provider":"codex","state":"active","sessionName":"Old","lastActivityAt":"2026-07-27T11:50:00Z","pid":1},{"id":"other","provider":"claude","state":"active","lastActivityAt":"2026-07-27T11:59:50Z"}]
        """
        let (tasks, health) = TasksCollector.parse(data: Data(json.utf8), now: now)
        n += check(health.status == .ok, "tasks health")
        n += check(tasks.count == 1, "tasks count \(tasks.count)")
        n += check(tasks.first?.title == "Build island", "task title")
        n += check(TitleSanitizer.sanitize("path/x") == "", "sanitize path")
        print("task fixtures ok")
        return n
    }

    static func runLiveSmoke() -> Int {
        var n = 0
        let paths = AppPaths.defaults()
        let now = Date()
        let (quota, qHealth) = QuotaCollector.read(fileURL: paths.codexBarHistory, now: now)
        print("live quota health=\(qHealth.status.rawValue) windows=\(quota.windows.map { "\($0.kind.rawValue):\($0.usedPercent)" })")
        n += check(qHealth.status == .ok || qHealth.errorCode != nil, "live quota returned health")

        let (tasks, tHealth) = TasksCollector.collect(cliURL: paths.codexBarCLI, now: now)
        print("live tasks health=\(tHealth.status.rawValue) running=\(tasks.count) titles=\(tasks.map(\.title))")
        n += check(tHealth.status == .ok, "live CodexBarCLI sessions")

        // Token scan can be heavy; only sample today's folder via a bounded collector call with timeout feel.
        let started = Date()
        let tokens = TokensCollector()
        let (usage, minutes, summary, tokHealth) = tokens.collect(codexHome: paths.codexHome, now: now)
        let elapsed = Date().timeIntervalSince(started)
        let activeMinutes = minutes.filter { $0.totalTokens > 0 }.count
        print(
            "live tokens health=\(tokHealth.status.rawValue) total=\(usage.totalTokens) hour=\(summary.caption) minutePoints=\(minutes.count) activeMinutes=\(activeMinutes) elapsed=\(String(format: "%.1f", elapsed))s"
        )
        n += check(tokHealth.status == .ok, "live tokens collect")
        n += check(minutes.count == 60, "live minute series length")
        n += check(!summary.caption.isEmpty, "hour summary caption")
        n += check(elapsed < 120, "token scan finished under 120s")
        return n
    }
}
