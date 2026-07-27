import Foundation
import CodexIslandCore

@main
struct CodexIslandSmoke {
    static func main() throws {
        var failures = 0
        failures += runQuotaTests()
        failures += runTokenTests()
        failures += runTokenIndexTests()
        failures += runTaskTests()
        failures += runOpenCodeLiveSmoke()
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
        n += check(usage.inputTokens == 120, "input tokens \(usage.inputTokens)")
        n += check(usage.cachedInputTokens == 40, "cached tokens")
        n += check(usage.outputTokens == 30, "output tokens")
        n += check(usage.totalTokens == 150, "total tokens")
        n += check(abs(usage.estimatedUSD - 0.001005625) < 0.0000001, "usd \(usage.estimatedUSD)")
        n += check(!usage.costPartial, "cost partial")

        // First real turn and later delta land in their own minute buckets.
        let series = collector.minuteSeries(now: now, minutes: 60)
        n += check(series.count == 60, "minute series length \(series.count)")
        let active = series.filter { $0.totalTokens > 0 }
        n += check(active.count == 2, "active minutes \(active.count)")
        n += check(active.allSatisfy { $0.totalTokens == 75 }, "minute tokens \(active.map(\.totalTokens))")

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
        n += check(replayUsage.totalTokens == 0, "legacy replay discarded \(replayUsage.totalTokens)")

        let fork = TokensCollector()
        let forkJSONL = """
        {"timestamp":"2026-07-27T09:20:00.101Z","type":"session_meta","payload":{"id":"child","forked_from_id":"parent","source":{"subagent":{"thread_spawn":{"parent_thread_id":"parent"}}}}}
        {"timestamp":"2026-07-27T09:20:00.102Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":100,"cached_input_tokens":20,"output_tokens":10,"total_tokens":110},"total_token_usage":{"input_tokens":100,"cached_input_tokens":20,"output_tokens":10,"total_tokens":110}}}}
        {"timestamp":"2026-07-27T09:20:00.103Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":200,"cached_input_tokens":40,"output_tokens":20,"total_tokens":220},"total_token_usage":{"input_tokens":300,"cached_input_tokens":60,"output_tokens":30,"total_tokens":330}}}}
        {"timestamp":"2026-07-27T09:20:00.218Z","type":"event_msg","payload":{"type":"thread_settings_applied"}}
        {"timestamp":"2026-07-27T09:20:12Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":50,"cached_input_tokens":10,"output_tokens":5,"total_tokens":55},"total_token_usage":{"input_tokens":350,"cached_input_tokens":70,"output_tokens":35,"total_tokens":385}}}}
        """
        do {
            try fork.ingestJSONL(data: Data(forkJSONL.utf8), path: "fork.jsonl", now: now)
        } catch {
            return check(false, "fork ingest \(error)")
        }
        let forkUsage = fork.aggregate(now: now)
        n += check(forkUsage.totalTokens == 55, "fork bootstrap excluded \(forkUsage.totalTokens)")

        let reset = TokensCollector()
        let resetBaseline = """
        {"timestamp":"2026-07-27T09:30:00Z","type":"event_msg","payload":{"type":"token_count","model":"gpt-5.6-sol","total_token_usage":{"input_tokens":500,"cached_input_tokens":100,"output_tokens":80,"total_tokens":580}}}
        """
        let resetTurn = """
        {"timestamp":"2026-07-27T09:31:00Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":5,"cached_input_tokens":1,"output_tokens":2,"total_tokens":7},"total_token_usage":{"input_tokens":20,"cached_input_tokens":5,"output_tokens":3,"total_tokens":23}}}}
        """
        do {
            try reset.ingestJSONL(data: Data(resetBaseline.utf8), path: "reset.jsonl", now: now)
            try reset.ingestJSONL(data: Data(resetTurn.utf8), path: "reset.jsonl", now: now)
        } catch {
            return check(false, "reset ingest \(error)")
        }
        let resetUsage = reset.aggregate(now: now)
        n += check(resetUsage.totalTokens == 7, "reset uses last turn \(resetUsage.totalTokens)")

        let models = TokensCollector()
        let modelFixtures = [
            ("sol.jsonl", "gpt-5.6-sol", 40),
            ("terra.jsonl", "gpt-5.6-terra", 30),
            ("luna.jsonl", "gpt-5.6-luna", 20),
            ("other.jsonl", "future-model", 10),
        ]
        for (index, fixture) in modelFixtures.enumerated() {
            let line = """
            {"timestamp":"2026-07-27T09:4\(index):00Z","type":"event_msg","payload":{"type":"token_count","model":"\(fixture.1)","last_token_usage":{"input_tokens":\(fixture.2),"cached_input_tokens":0,"output_tokens":0,"total_tokens":\(fixture.2)},"total_token_usage":{"input_tokens":\(fixture.2),"cached_input_tokens":0,"output_tokens":0,"total_tokens":\(fixture.2)}}}
            """
            do {
                try models.ingestJSONL(data: Data(line.utf8), path: fixture.0, now: now)
            } catch {
                return check(false, "model fixture \(error)")
            }
        }
        let shares = models.hourSummary(now: now).modelShares.map(\.model)
        n += check(shares == ["sol", "terra", "luna", "其他"], "top-three model shares \(shares)")

        let minuteWindow = TokensCollector()
        let minuteWindowJSONL = """
        {"timestamp":"2026-07-27T09:00:50Z","type":"event_msg","payload":{"type":"token_count","model":"gpt-5.6-sol","last_token_usage":{"input_tokens":40,"cached_input_tokens":0,"output_tokens":0,"total_tokens":40},"total_token_usage":{"input_tokens":40,"cached_input_tokens":0,"output_tokens":0,"total_tokens":40}}}
        {"timestamp":"2026-07-27T09:01:00Z","type":"event_msg","payload":{"type":"token_count","model":"gpt-5.6-sol","last_token_usage":{"input_tokens":60,"cached_input_tokens":0,"output_tokens":0,"total_tokens":60},"total_token_usage":{"input_tokens":100,"cached_input_tokens":0,"output_tokens":0,"total_tokens":100}}}
        """
        do {
            try minuteWindow.ingestJSONL(
                data: Data(minuteWindowJSONL.utf8),
                path: "minute-window.jsonl",
                now: ISO8601Parsing.date(from: "2026-07-27T10:00:45Z")!
            )
        } catch {
            return check(false, "minute window fixture \(error)")
        }
        let minuteSummary = minuteWindow.hourSummary(
            now: ISO8601Parsing.date(from: "2026-07-27T10:00:45Z")!
        )
        n += check(minuteSummary.totalTokens == 60, "hour window aligns to 60 minute buckets")

        let sharedFixtures: [(String, Int64, Int64, Int64)] = [
            ("normal", 120, 40, 30),
            ("fork", 50, 10, 5),
            ("reset", 5, 1, 2),
            ("missing-last", 20, 5, 10),
            ("legacy", 10, 2, 1),
        ]
        let fixturesRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("testdata/token_semantics_v2", isDirectory: true)
        for fixture in sharedFixtures {
            let shared = TokensCollector()
            do {
                let data = try Data(
                    contentsOf: fixturesRoot.appendingPathComponent("\(fixture.0).jsonl")
                )
                try shared.ingestJSONL(data: data, path: "\(fixture.0).jsonl", now: now)
            } catch {
                return check(false, "shared token fixture \(fixture.0): \(error)")
            }
            let sharedUsage = shared.aggregate(now: now)
            n += check(sharedUsage.inputTokens == fixture.1, "\(fixture.0) shared input")
            n += check(sharedUsage.cachedInputTokens == fixture.2, "\(fixture.0) shared cached")
            n += check(sharedUsage.outputTokens == fixture.3, "\(fixture.0) shared output")
        }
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

    static func runTokenIndexTests() -> Int {
        var n = 0
        let now = ISO8601Parsing.date(from: "2026-07-27T10:00:00Z")!
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return check(false, "create token index fixture directory \(error)")
        }
        defer { try? FileManager.default.removeItem(at: directory) }
        let indexURL = directory.appendingPathComponent("token-index-v2.json")
        let jsonl = """
        {"timestamp":"2026-07-27T09:40:00Z","type":"event_msg","payload":{"type":"token_count","model":"gpt-5.6-sol","last_token_usage":{"input_tokens":40,"cached_input_tokens":10,"output_tokens":4,"total_tokens":44},"total_token_usage":{"input_tokens":40,"cached_input_tokens":10,"output_tokens":4,"total_tokens":44}}}
        """
        do {
            let first = TokensCollector(indexURL: indexURL)
            try first.ingestJSONL(data: Data(jsonl.utf8), path: "persist.jsonl", now: now)
            try first.saveIndex()
            let restored = TokensCollector(indexURL: indexURL)
            let usage = restored.aggregate(now: now)
            n += check(usage.totalTokens == 44, "persisted token total \(usage.totalTokens)")
            n += check(restored.loadedPersistentIndex, "persistent token index loaded")
        } catch {
            return check(false, "token index persistence \(error)")
        }

        let codexHome = directory.appendingPathComponent("codex", isDirectory: true)
        let sessions = codexHome.appendingPathComponent("sessions/2026/07/27", isDirectory: true)
        let archived = codexHome.appendingPathComponent("archived_sessions", isDirectory: true)
        let liveFile = sessions.appendingPathComponent("rollout.jsonl")
        let archivedFile = archived.appendingPathComponent("rollout.jsonl")
        do {
            try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: archived, withIntermediateDirectories: true)
            try Data((jsonl + "\n").utf8).write(to: liveFile)
            try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: liveFile.path)
            let moving = TokensCollector()
            let firstUsage = moving.collect(codexHome: codexHome, now: now).0
            try FileManager.default.moveItem(at: liveFile, to: archivedFile)
            let secondUsage = moving.collect(codexHome: codexHome, now: now).0
            n += check(firstUsage.totalTokens == 44, "initial moved-file total \(firstUsage.totalTokens)")
            n += check(secondUsage.totalTokens == 44, "archived file not duplicated \(secondUsage.totalTokens)")
        } catch {
            return check(false, "token file move fixture \(error)")
        }
        print("token index fixtures ok")
        return n
    }

    static func runOpenCodeLiveSmoke() -> Int {
        var n = 0
        let collector = OpenCodeCollector()
        let ok = collector.openDatabase()
        n += check(ok, "OpenCode DB open")
        if !ok {
            print("OpenCode DB not found (expected if not installed)")
            return n
        }
        let schema = collector.schema
        n += check(schema.level >= .v1, "OpenCode schema level >= v1, got \(schema.level)")
        print("OpenCode schema=\(schema.level) hasMessage=\(schema.hasMessage) hasSessionMessage=\(schema.hasSessionMessage)")
        print("OpenCode sessionMessageRowCount=\(schema.sessionMessageRowCount) tables: session=\(schema.sessionColumns.count) cols, sm=\(schema.sessionMessageColumns.count) cols")

        let now = Date()
        let snap = collector.snapshot(now: now)
        n += check(snap.rollingUsage.totalTokens > 0 || snap.health.contains { $0.status == .ok },
                   "OpenCode has token data or healthy")
        n += check(snap.hourSummary.totalTokens >= 0, "OpenCode hour summary present")

        let activeMinutes = snap.minuteUsage.filter { $0.totalTokens > 0 }.count
        print("OpenCode source=\(snap.source.rawValue) totalTokens=\(snap.rollingUsage.totalTokens) hourTotal=\(snap.hourSummary.totalTokens) cost=\(String(format: "%.4f", snap.rollingUsage.estimatedUSD)) tasks=\(snap.tasks.count) activeMinutes=\(activeMinutes) schema=\(schema.level.rawValue)")

        if snap.rollingUsage.totalTokens > 0 {
            n += check(snap.rollingUsage.estimatedUSD > 0, "OpenCode cost > 0")
        }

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
        let tokens = TokensCollector(indexURL: TokensCollector.defaultIndexURL())
        let hadTokenIndex = tokens.loadedPersistentIndex
        let (usage, minutes, summary, tokHealth) = tokens.collect(codexHome: paths.codexHome, now: now)
        let elapsed = Date().timeIntervalSince(started)
        let activeMinutes = minutes.filter { $0.totalTokens > 0 }.count
        print(
            "live tokens health=\(tokHealth.status.rawValue) total=\(usage.totalTokens) input=\(usage.inputTokens) cached=\(usage.cachedInputTokens) output=\(usage.outputTokens) cost=\(String(format: "%.6f", usage.estimatedUSD)) hourTotal=\(summary.totalTokens) hour=\(summary.caption) minutePoints=\(minutes.count) activeMinutes=\(activeMinutes) elapsed=\(String(format: "%.1f", elapsed))s"
        )
        n += check(tokHealth.status == .ok, "live tokens collect")
        n += check(minutes.count == 60, "live minute series length")
        n += check(!summary.caption.isEmpty, "hour summary caption")
        if hadTokenIndex {
            n += check(elapsed < 3, "indexed token scan finished under 3s (\(elapsed)s)")
        } else {
            n += check(elapsed < 120, "initial token rebuild finished under 120s")
        }
        return n
    }
}
