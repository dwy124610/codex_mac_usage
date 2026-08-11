import Foundation
import CodexIslandCore

@main
struct CodexIslandSmoke {
    static func main() async throws {
        var failures = 0
        failures += runQuotaTests()
        failures += runQuotaLimitPriorityTests()
        failures += await runOpenCodeQuotaTests()
        failures += runOpenCodePathTests()
        failures += runOpenCodeCorruptionTests()
        failures += runSameSourceMergeTests()
        failures += runTokenTests()
        failures += runUsageStatisticsTests()
        failures += runPresentationModelTests()
        failures += runTokenIndexTests()
        failures += runTaskTests()
        failures += runGrokTasksTests()
        failures += runGrokLocalUsageTests()
        failures += runUnifiedSnapshotTests()
        failures += runOpenCodePaginationTests()
        failures += await runUsageCoordinatorEnablementTests()
        failures += runAppVisibleSourceTests()
        failures += runSingleInstanceTests()
        if shouldRunOpenCodeLiveSmoke() {
            failures += runOpenCodeLiveSmoke()
        } else {
            print("OpenCode live smoke skipped (set CODEX_ISLAND_RUN_OPENCODE_LIVE=1 to enable)")
        }
        if shouldRunLiveSmoke() {
            failures += runLiveSmoke()
        } else {
            print("Environment live smoke skipped (set CODEX_ISLAND_RUN_LIVE=1 to enable)")
        }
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

    static func shouldRunOpenCodeLiveSmoke(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        environment["CODEX_ISLAND_RUN_OPENCODE_LIVE"] == "1"
    }

    static func shouldRunLiveSmoke(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        environment["CODEX_ISLAND_RUN_LIVE"] == "1"
    }

    static func runQuotaTests() -> Int {
        var n = 0
        let now = ISO8601Parsing.date(from: "2026-07-27T12:00:00Z")!

        let liveTokens = TokensCollector()
        let liveSession = """
        {"timestamp":"2026-07-27T11:59:30Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":10,"cached_input_tokens":0,"cache_write_input_tokens":0,"output_tokens":2,"total_tokens":12},"last_token_usage":{"input_tokens":10,"cached_input_tokens":0,"cache_write_input_tokens":0,"output_tokens":2,"total_tokens":12}},"rate_limits":{"limit_id":"codex","primary":{"used_percent":12.0,"window_minutes":10080,"resets_at":1785672000},"secondary":null}}}
        """
        do {
            try liveTokens.ingestJSONL(data: Data(liveSession.utf8), now: now)
        } catch {
            return n + check(false, "ingest live Codex quota fixture \(error)")
        }
        let (liveQuota, liveHealth) = liveTokens.latestQuota(now: now)
        n += check(liveQuota?.percent(for: .weekly) == 12, "live Codex session quota wins")
        n += check(liveHealth?.status == .ok, "live Codex session quota health")
        let quotaDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: quotaDirectory,
                withIntermediateDirectories: true
            )
            let source = TelemetryEngine(
                paths: AppPaths(
                    codexHome: quotaDirectory.appendingPathComponent("codex")
                ),
                tokens: liveTokens
            ).pollSource(now: now)
            n += check(
                source.quota?.percent(for: .weekly) == 12,
                "telemetry uses live session quota"
            )
        } catch {
            n += check(false, "create live Codex quota fixture \(error)")
        }
        try? FileManager.default.removeItem(at: quotaDirectory)
        print("quota fixtures ok")
        return n
    }

    static func runQuotaLimitPriorityTests() -> Int {
        var n = 0
        let now = ISO8601Parsing.date(from: "2026-08-12T00:00:00Z")!
        let tokens = TokensCollector()
        // Primary account reports 71% at 08-10; a secondary model limit reports a
        // fresh 0% at 08-11. The 0% must not override the primary 71%.
        let older = """
        {"timestamp":"2026-08-10T22:41:00Z","type":"event_msg","payload":{"type":"token_count","info":{},"rate_limits":{"limit_id":"codex","primary":{"used_percent":71.0,"window_minutes":10080,"resets_at":1786825787},"secondary":null}}}
        """
        let newerSpark = """
        {"timestamp":"2026-08-11T23:42:00Z","type":"event_msg","payload":{"type":"token_count","info":{},"rate_limits":{"limit_id":"codex_bengalfox","primary":{"used_percent":0.0,"window_minutes":10080,"resets_at":1787096423},"secondary":null}}}
        """
        do {
            try tokens.ingestJSONL(data: Data(older.utf8), now: now)
            try tokens.ingestJSONL(data: Data(newerSpark.utf8), now: now)
        } catch {
            return n + check(false, "ingest quota priority fixture \(error)")
        }
        let (quota, health) = tokens.latestQuota(now: now)
        n += check(
            quota?.percent(for: .weekly) == 71.0,
            "primary codex quota survives newer secondary limit"
        )
        n += check(
            quota?.resetsAt(for: .weekly) == Date(timeIntervalSince1970: 1786825787),
            "primary quota resetsAt retained"
        )
        n += check(health?.status == .error, "stale primary quota health")

        // Reverse order: secondary appears first, then the primary account updates.
        let sparkFirst = TokensCollector()
        do {
            try sparkFirst.ingestJSONL(data: Data(newerSpark.utf8), now: now)
            try sparkFirst.ingestJSONL(data: Data(older.utf8), now: now)
        } catch {
            return n + check(false, "ingest quota priority fixture (reversed) \(error)")
        }
        let (quota2, _) = sparkFirst.latestQuota(now: now)
        n += check(
            quota2?.percent(for: .weekly) == 71.0,
            "primary codex quota wins even when it arrives second"
        )

        print("quota limit priority fixtures ok")
        return n
    }

    static func runOpenCodeQuotaTests() async -> Int {
        var n = 0
        let now = ISO8601Parsing.date(from: "2026-07-29T10:00:00Z")!
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return check(false, "create OpenCode quota fixture directory \(error)")
        }
        defer { try? FileManager.default.removeItem(at: directory) }

        func ms(_ iso: String) -> Int64 {
            Int64(ISO8601Parsing.date(from: iso)!.timeIntervalSince1970 * 1000)
        }

        // part + message tables (current opencode schema).
        let dbURL = directory.appendingPathComponent("opencode.db")
        let messages: [(String, Int64, String)] = [
            ("m1", ms("2026-07-29T06:00:00Z"), "3.0"),
            ("m2", ms("2026-07-29T09:00:00Z"), "1.5"),
            ("m3", ms("2026-07-28T00:00:00Z"), "6.0"),
            ("m4", ms("2026-07-25T00:00:00Z"), "99.0"),
        ]
        let partCosts: [String: String] = ["m1": "3.0", "m2": "1.5", "m3": "6.0", "m4": "99.0"]
        var sql = "CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT, time_created INTEGER, data TEXT);"
        sql += "CREATE TABLE part (id TEXT PRIMARY KEY, message_id TEXT, time_created INTEGER, data TEXT);"
        for (id, created, _) in messages {
            sql += "INSERT INTO message (id, session_id, time_created, data) VALUES ('\(id)','s1',\(created),'{\"providerID\":\"opencode-go\",\"role\":\"assistant\",\"cost\":3,\"time\":{\"created\":\(created)}}');"
        }
        for (id, cost) in partCosts {
            let created = messages.first { $0.0 == id }!.1
            sql += "INSERT INTO part (id, message_id, time_created, data) VALUES ('p\(id)','\(id)',\(created),'{\"type\":\"step-finish\",\"cost\":\(cost),\"time\":{\"created\":\(created)}}');"
        }
        let authURL = directory.appendingPathComponent("auth.json")
        try? Data(#"{"opencode-go":{"key":"test-key"}}"#.utf8).write(to: authURL)
        do {
            try runSQLite(databaseURL: dbURL, sql: sql)
        } catch {
            return check(false, "seed OpenCode quota fixture \(error)")
        }

        let collector = OpenCodeQuotaCollector(databaseURL: dbURL, authURL: authURL)
        let (quota, health) = await collector.collect(now: now)
        n += check(health.status == .ok, "OpenCode local quota health")
        n += check(
            quota.percent(for: .fiveHour) == 37.5,
            "OpenCode five-hour percent (3+1.5)/12"
        )
        n += check(
            quota.percent(for: .weekly) == 35.0,
            "OpenCode weekly percent (3+1.5+6)/30"
        )
        n += check(
            quota.resetsAt(for: .fiveHour)
                == ISO8601Parsing.date(from: "2026-07-29T11:00:00Z"),
            "OpenCode five-hour reset = oldest session + 5h"
        )
        n += check(
            quota.resetsAt(for: .weekly)
                == ISO8601Parsing.date(from: "2026-08-03T00:00:00Z"),
            "OpenCode weekly reset = UTC week end"
        )

        // message-only database (no part table) falls back to message costs.
        let messageOnlyURL = directory.appendingPathComponent("message-only.db")
        var messageSQL = "CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT, time_created INTEGER, data TEXT);"
        for (id, created, cost) in messages {
            messageSQL += "INSERT INTO message (id, session_id, time_created, data) VALUES ('\(id)','s1',\(created),'{\"providerID\":\"opencode-go\",\"role\":\"assistant\",\"cost\":\(cost),\"time\":{\"created\":\(created)}}');"
        }
        do {
            try runSQLite(databaseURL: messageOnlyURL, sql: messageSQL)
        } catch {
            return n + check(false, "seed message-only fixture \(error)")
        }
        let messageOnlyCollector = OpenCodeQuotaCollector(
            databaseURL: messageOnlyURL,
            authURL: authURL
        )
        let (moQuota, moHealth) = await messageOnlyCollector.collect(now: now)
        n += check(moHealth.status == .ok, "message-only quota health")
        n += check(
            moQuota.percent(for: .weekly) == 35.0,
            "message-only weekly percent"
        )

        // Empty database without auth → unavailable.
        let emptyURL = directory.appendingPathComponent("empty.db")
        do {
            try runSQLite(
                databaseURL: emptyURL,
                sql: "CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT, time_created INTEGER, data TEXT);"
            )
        } catch {
            return n + check(false, "seed empty fixture \(error)")
        }
        let missingAuthURL = directory.appendingPathComponent("no-auth.json")
        try? Data("{}".utf8).write(to: missingAuthURL)
        let emptyCollector = OpenCodeQuotaCollector(
            databaseURL: emptyURL,
            authURL: missingAuthURL
        )
        let (emptyQuota, emptyHealth) = await emptyCollector.collect(now: now)
        n += check(emptyQuota.windows.isEmpty, "empty OpenCode quota dropped")
        n += check(
            emptyHealth.errorCode == .sourceUnavailable,
            "empty OpenCode quota health"
        )

        print("OpenCode quota fixtures ok")
        return n
    }

    static func runOpenCodePathTests() -> Int {
        var n = 0
        let fileManager = FileManager.default
        let home = fileManager.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let dataDirectory = home.appendingPathComponent(
            ".local/share/opencode",
            isDirectory: true
        )
        do {
            try fileManager.createDirectory(
                at: dataDirectory,
                withIntermediateDirectories: true
            )
        } catch {
            return check(false, "create OpenCode path fixture directory \(error)")
        }
        defer { try? fileManager.removeItem(at: home) }

        let localDB = dataDirectory.appendingPathComponent("opencode.db")
        let fixtures: [URL: Data] = [
            localDB: Data("local-main".utf8),
            dataDirectory.appendingPathComponent("opencode.db-wal"): Data("local-wal".utf8),
            dataDirectory.appendingPathComponent("opencode.db-shm"): Data("local-shm".utf8),
            dataDirectory.appendingPathComponent("opencode.db.new"): Data("remote-main".utf8),
            dataDirectory.appendingPathComponent("opencode.db-wal.new"): Data("remote-wal".utf8),
            dataDirectory.appendingPathComponent("opencode.db-shm.new"): Data("remote-shm".utf8),
        ]
        do {
            for (url, data) in fixtures {
                try data.write(to: url)
            }
        } catch {
            return check(false, "write OpenCode path fixtures \(error)")
        }

        var cliCalls = 0
        let discovered = OpenCodePaths.discover(
            homeDirectory: home,
            cliResolver: {
                cliCalls += 1
                return nil
            }
        )
        n += check(discovered == localDB, "standard OpenCode DB wins path discovery")
        n += check(cliCalls == 0, "standard OpenCode DB avoids CLI process")
        n += check(
            OpenCodePaths.executorDatabasePath(homeDirectory: home)
                == home.appendingPathComponent(
                    ".local/share/codex-opencode-local/opencode/opencode.db"
                ),
            "isolated OpenCode executor DB path"
        )
        for (url, expected) in fixtures {
            let actual = try? Data(contentsOf: url)
            n += check(actual == expected, "path discovery leaves \(url.lastPathComponent) unchanged")
        }

        do {
            try fileManager.removeItem(at: localDB)
        } catch {
            return n + check(false, "remove standard OpenCode path fixture \(error)")
        }
        let cliDB = home.appendingPathComponent("cli-opencode.db")
        do {
            try Data("cli-main".utf8).write(to: cliDB)
        } catch {
            return n + check(false, "write OpenCode CLI fixture \(error)")
        }
        let fallback = OpenCodePaths.discover(
            homeDirectory: home,
            cliResolver: {
                cliCalls += 1
                return cliDB
            }
        )
        n += check(fallback == cliDB, "OpenCode CLI is final path fallback")
        n += check(cliCalls == 1, "OpenCode CLI fallback called exactly once")
        print("OpenCode path fixtures ok")
        return n
    }

    static func runSameSourceMergeTests() -> Int {
        var n = 0
        let now = ISO8601Parsing.date(from: "2026-07-29T02:00:00Z")!
        let minute = now.addingTimeInterval(-60)
        let firstTask = IslandTask(
            id: "shared",
            title: "旧标题",
            startedAt: now.addingTimeInterval(-120),
            lastActivityAt: now.addingTimeInterval(-90),
            source: .opencode
        )
        let newerTask = IslandTask(
            id: "shared",
            title: "新标题",
            startedAt: now.addingTimeInterval(-120),
            lastActivityAt: now.addingTimeInterval(-30),
            source: .opencode
        )
        let first = SourceSnapshot(
            source: .opencode,
            rollingUsage: RollingUsage(
                windowStart: now.addingTimeInterval(-86_400),
                windowEnd: now,
                inputTokens: 10,
                totalTokens: 10
            ),
            minuteUsage: [MinuteUsagePoint(minuteStart: minute, totalTokens: 10)],
            hourSummary: HourUsageSummary(totalTokens: 10),
            usageStatistics: SourceUsageStatistics(
                today: UsageMetrics(freshInputTokens: 10),
                lastHour: UsageMetrics(freshInputTokens: 10),
                last24Hours: UsageMetrics(freshInputTokens: 10)
            ),
            tasks: [firstTask],
            health: [CollectorHealth(collector: .tokens, status: .ok, checkedAt: now)]
        )
        let second = SourceSnapshot(
            source: .opencode,
            rollingUsage: RollingUsage(
                windowStart: now.addingTimeInterval(-86_400),
                windowEnd: now,
                cachedInputTokens: 20,
                totalTokens: 20
            ),
            minuteUsage: [MinuteUsagePoint(minuteStart: minute, totalTokens: 20)],
            hourSummary: HourUsageSummary(totalTokens: 20),
            usageStatistics: SourceUsageStatistics(
                today: UsageMetrics(cacheReadTokens: 20),
                lastHour: UsageMetrics(cacheReadTokens: 20),
                last24Hours: UsageMetrics(cacheReadTokens: 20)
            ),
            tasks: [newerTask],
            health: [CollectorHealth(collector: .tokens, status: .ok, checkedAt: now)]
        )
        guard let merged = SourceSnapshot.mergeSameSource([first, second], now: now) else {
            return check(false, "same-source snapshots merge")
        }
        n += check(merged.rollingUsage.totalTokens == 30, "same-source rolling usage summed")
        n += check(merged.usageStatistics.today.totalTokens == 30, "same-source today usage summed")
        n += check(merged.minuteUsage.first?.totalTokens == 30, "same-source minute usage summed")
        n += check(merged.tasks.count == 1, "same-source duplicate tasks removed")
        n += check(merged.tasks.first?.title == "新标题", "same-source newest task retained")
        print("same-source merge fixtures ok")
        return n
    }

    static func runOpenCodeCorruptionTests() -> Int {
        var n = 0
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let databaseURL = directory.appendingPathComponent("corrupt.db")
        do {
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            try Data("not a sqlite database".utf8).write(to: databaseURL)
        } catch {
            return check(false, "create corrupt OpenCode fixture \(error)")
        }
        defer { try? fileManager.removeItem(at: directory) }

        let collector = OpenCodeCollector()
        let opened = collector.openDatabase(userDefinedPath: databaseURL.path)
        n += check(!opened, "corrupt OpenCode DB is rejected during open")
        let snapshot = collector.snapshot(now: Date())
        let tokenHealth = snapshot.health.first { $0.collector == .tokens }
        n += check(tokenHealth?.status == .error, "corrupt OpenCode DB reports error health")
        n += check(
            tokenHealth?.errorCode == .sourceUnavailable,
            "corrupt OpenCode DB reports source unavailable"
        )
        print("OpenCode corruption fixtures ok")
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

        // Alias robustness: "…luna…" / bare gpt-5.6 map correctly via modelStatistics.
        let aliasCheck = TokensCollector()
        let aliasJSONL = """
        {"timestamp":"2026-07-27T09:55:00Z","type":"turn_context","payload":{"model":"GPT-5.6-Luna-Preview"}}
        {"timestamp":"2026-07-27T09:55:01Z","type":"event_msg","payload":{"type":"token_count","last_token_usage":{"input_tokens":80,"cached_input_tokens":40,"cache_write_input_tokens":0,"output_tokens":10,"total_tokens":90},"total_token_usage":{"input_tokens":80,"cached_input_tokens":40,"cache_write_input_tokens":0,"output_tokens":10,"total_tokens":90}}}
        {"timestamp":"2026-07-27T09:55:02Z","type":"turn_context","payload":{"model":"gpt-5.6"}}
        {"timestamp":"2026-07-27T09:55:03Z","type":"event_msg","payload":{"type":"token_count","last_token_usage":{"input_tokens":20,"cached_input_tokens":0,"cache_write_input_tokens":0,"output_tokens":5,"total_tokens":25},"total_token_usage":{"input_tokens":100,"cached_input_tokens":40,"cache_write_input_tokens":0,"output_tokens":15,"total_tokens":115}}}
        """
        do {
            try aliasCheck.ingestJSONL(data: Data(aliasJSONL.utf8), path: "alias.jsonl", now: now)
        } catch {
            return check(false, "alias ingest \(error)")
        }
        let aliasKeys = aliasCheck.modelStatistics(now: now).map(\.modelKey)
        n += check(aliasKeys.contains("luna"), "alias maps *luna* → luna \(aliasKeys)")
        n += check(aliasKeys.contains("sol"), "alias maps gpt-5.6 → sol \(aliasKeys)")
        if let luna = aliasCheck.modelStatistics(now: now).first(where: { $0.modelKey == "luna" }) {
            n += check(luna.today.cacheReadTokens == 40, "luna cache read tracked")
            n += check(
                luna.today.cacheHitRate.map { abs($0 - 0.5) < 0.01 } == true,
                "luna hit rate ~50%"
            )
        }

        let breakdowns = models.modelStatistics(now: now)
        n += check(
            breakdowns.map(\.modelKey) == ["sol", "terra", "luna", "other"],
            "model breakdown keys \(breakdowns.map(\.modelKey))"
        )
        if let sol = breakdowns.first(where: { $0.modelKey == "sol" }) {
            n += check(sol.today.inputTokens == 40, "sol input \(sol.today.inputTokens)")
            n += check(sol.today.outputTokens == 0, "sol output \(sol.today.outputTokens)")
            n += check(
                sol.today.sharePercent(of: 100).map { abs($0 - 40) < 0.01 } == true,
                "sol share of 100 tokens"
            )
        } else {
            n += check(false, "sol breakdown missing")
        }
        if let luna = breakdowns.first(where: { $0.modelKey == "luna" }) {
            n += check(luna.last24Hours.inputTokens == 20, "luna 24h input")
            n += check(luna.modelID == "gpt-5.6-luna", "luna model id \(luna.modelID)")
        } else {
            n += check(false, "luna breakdown missing")
        }

        // Explicit input/output split across sol + luna.
        let ioSplit = TokensCollector()
        let ioJSONL = """
        {"timestamp":"2026-07-27T09:50:00Z","type":"event_msg","payload":{"type":"token_count","model":"gpt-5.6-sol","last_token_usage":{"input_tokens":100,"cached_input_tokens":20,"cache_write_input_tokens":0,"output_tokens":30,"total_tokens":130},"total_token_usage":{"input_tokens":100,"cached_input_tokens":20,"cache_write_input_tokens":0,"output_tokens":30,"total_tokens":130}}}
        {"timestamp":"2026-07-27T09:51:00Z","type":"event_msg","payload":{"type":"token_count","model":"gpt-5.6-luna","last_token_usage":{"input_tokens":50,"cached_input_tokens":10,"cache_write_input_tokens":0,"output_tokens":20,"total_tokens":70},"total_token_usage":{"input_tokens":50,"cached_input_tokens":10,"cache_write_input_tokens":0,"output_tokens":20,"total_tokens":70}}}
        """
        do {
            try ioSplit.ingestJSONL(data: Data(ioJSONL.utf8), path: "io-split.jsonl", now: now)
        } catch {
            return check(false, "io-split ingest \(error)")
        }
        let ioBreakdowns = ioSplit.modelStatistics(now: now)
        n += check(ioBreakdowns.count == 2, "io-split model count \(ioBreakdowns.count)")
        if let sol = ioBreakdowns.first(where: { $0.modelKey == "sol" }),
           let luna = ioBreakdowns.first(where: { $0.modelKey == "luna" }) {
            n += check(sol.today.inputTokens == 100, "io sol input \(sol.today.inputTokens)")
            n += check(sol.today.outputTokens == 30, "io sol output \(sol.today.outputTokens)")
            n += check(luna.today.inputTokens == 50, "io luna input \(luna.today.inputTokens)")
            n += check(luna.today.outputTokens == 20, "io luna output \(luna.today.outputTokens)")
            let total = sol.today.totalTokens + luna.today.totalTokens
            n += check(total == 200, "io combined total \(total)")
            n += check(
                sol.today.sharePercent(of: total).map { abs($0 - 65) < 0.1 } == true,
                "io sol share ~65%"
            )
            n += check(
                luna.today.sharePercent(of: total).map { abs($0 - 35) < 0.1 } == true,
                "io luna share ~35%"
            )
        } else {
            n += check(false, "io-split sol/luna missing")
        }

        let mergedModels = ModelUsageBreakdown.merge([
            ModelUsageBreakdown(
                modelKey: "sol",
                modelID: "gpt-5.6-sol",
                today: UsageMetrics(freshInputTokens: 10, outputTokens: 5)
            ),
            ModelUsageBreakdown(
                modelKey: "sol",
                modelID: "gpt-5.6-sol",
                today: UsageMetrics(freshInputTokens: 20, outputTokens: 10)
            ),
            ModelUsageBreakdown(
                modelKey: "luna",
                modelID: "gpt-5.6-luna",
                today: UsageMetrics(freshInputTokens: 5, outputTokens: 2)
            ),
        ])
        n += check(mergedModels.count == 2, "merge model count")
        n += check(
            mergedModels.first(where: { $0.modelKey == "sol" })?.today.inputTokens == 30,
            "merge sol input"
        )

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

    static func runUsageStatisticsTests() -> Int {
        var n = 0
        let metrics = UsageMetrics(
            freshInputTokens: 10,
            cacheReadTokens: 80,
            cacheWriteTokens: 10,
            outputTokens: 15,
            reasoningTokens: 5,
            requestCount: 1,
            estimatedUSD: 0.25,
            costPartial: false
        )
        n += check(metrics.totalTokens == 120, "canonical token buckets sum to total")
        n += check(
            abs((metrics.cacheHitRate ?? 0) - 0.8) < 0.000_001,
            "cache hit rate uses all input buckets"
        )
        n += check(
            UsageMetrics().cacheHitRate == nil,
            "zero-input cache hit rate is unavailable"
        )
        n += check(
            !(UsageMetrics(requestCountKnown: false).requestCountKnown),
            "unknown request counts stay explicitly unavailable"
        )

        let now = ISO8601Parsing.date(from: "2026-07-28T02:00:00Z")!
        let collector = TokensCollector()
        let jsonl = """
        {"timestamp":"2026-07-27T03:00:00Z","type":"event_msg","payload":{"type":"token_count","model":"gpt-5.6-sol","last_token_usage":{"input_tokens":100,"cached_input_tokens":80,"cache_write_input_tokens":10,"output_tokens":20,"total_tokens":120},"total_token_usage":{"input_tokens":100,"cached_input_tokens":80,"cache_write_input_tokens":10,"output_tokens":20,"total_tokens":120}}}
        {"timestamp":"2026-07-28T01:30:00Z","type":"event_msg","payload":{"type":"token_count","model":"gpt-5.6-sol","last_token_usage":{"input_tokens":50,"cached_input_tokens":30,"cache_write_input_tokens":5,"output_tokens":10,"total_tokens":60},"total_token_usage":{"input_tokens":50,"cached_input_tokens":30,"cache_write_input_tokens":5,"output_tokens":10,"total_tokens":60}}}
        """
        do {
            try collector.ingestJSONL(data: Data(jsonl.utf8), path: "statistics.jsonl", now: now)
        } catch {
            return check(false, "usage statistics ingest \(error)")
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let statistics = collector.statistics(now: now, calendar: calendar)
        n += check(statistics.today.totalTokens == 60, "today starts at local midnight")
        n += check(statistics.lastHour.totalTokens == 60, "last hour includes recent event")
        n += check(statistics.last24Hours.totalTokens == 180, "last 24h includes prior-day event")
        n += check(statistics.today.requestCount == 1, "today request count")
        n += check(statistics.last24Hours.requestCount == 2, "24h request count")
        n += check(statistics.lastHourTrend.count == 60, "last hour has 60 minute buckets")
        n += check(statistics.last24HoursTrend.count == 24, "last 24h has 24 hourly buckets")
        n += check(
            statistics.lastHourTrend.reduce(0) { $0 + $1.metrics.totalTokens }
                == statistics.lastHour.totalTokens,
            "hour trend sum matches hour total"
        )
        n += check(
            statistics.last24HoursTrend.reduce(0) { $0 + $1.metrics.totalTokens }
                == statistics.last24Hours.totalTokens,
            "24h trend sum matches 24h total"
        )
        print("usage statistics fixtures ok")
        return n
    }

    static func runPresentationModelTests() -> Int {
        var n = 0
        let annotationStart = ISO8601Parsing.date(from: "2026-07-28T01:00:00Z")!
        let annotationSeries: [UsageSource: [UsageTrendPoint]] = [
            .codex: [
                UsageTrendPoint(
                    bucketStart: annotationStart,
                    metrics: UsageMetrics(freshInputTokens: 900, estimatedUSD: 0.09)
                ),
                UsageTrendPoint(
                    bucketStart: annotationStart.addingTimeInterval(20 * 60),
                    metrics: UsageMetrics(freshInputTokens: 700, estimatedUSD: 0.07)
                ),
            ],
            .opencode: [
                UsageTrendPoint(
                    bucketStart: annotationStart.addingTimeInterval(60),
                    metrics: UsageMetrics(freshInputTokens: 800, estimatedUSD: 0.08)
                ),
                UsageTrendPoint(
                    bucketStart: annotationStart.addingTimeInterval(40 * 60),
                    metrics: UsageMetrics(freshInputTokens: 600, estimatedUSD: 0.06)
                ),
            ],
        ]
        let annotations = UsageTrendAnnotationPicker.pick(
            series: annotationSeries,
            limit: 3,
            minimumTimeSeparation: 12 * 60
        )
        n += check(annotations.count == 3, "chart annotation limit")
        n += check(
            annotations.map(\.point.metrics.totalTokens) == [900, 700, 600],
            "chart annotations keep globally separated peaks in time order"
        )
        n += check(
            zip(annotations, annotations.dropFirst()).allSatisfy {
                $1.point.bucketStart.timeIntervalSince($0.point.bucketStart) >= 12 * 60
            },
            "chart annotations never overlap across sources"
        )
        n += check(
            ResetFormatting.tokens(1_040_000_000) == "1.0B",
            "billion token formatting"
        )
        n += check(
            ResetFormatting.hitRate(0.978_04) == "97.8%",
            "cache hit-rate formatting"
        )
        n += check(
            ResetFormatting.hitRate(nil) == "—",
            "unavailable cache hit rate"
        )
        let resetAt = ISO8601Parsing.date(from: "2026-07-30T12:00:00Z")!
        let now = ISO8601Parsing.date(from: "2026-07-28T10:30:00Z")!
        n += check(
            ResetFormatting.countdownDHM(resetAt, now: now) == "2天 1小时 30分",
            "weekly reset countdown DHM"
        )
        n += check(
            ResetFormatting.countdownCompact(resetAt, now: now) == "2天1时",
            "weekly reset countdown compact"
        )
        n += check(
            PetResolver.resolve(
                running: 0,
                calibrating: true,
                allSourcesUnavailable: false
            ) == .waiting,
            "Zhumi waits during calibration"
        )
        n += check(
            PetResolver.resolve(
                running: 2,
                calibrating: false,
                allSourcesUnavailable: false,
                unseen: 1
            ) == .working,
            "Zhumi active-task state wins over attention signals"
        )
        n += check(
            PetResolver.resolve(
                running: 0,
                calibrating: false,
                allSourcesUnavailable: true
            ) == .attention,
            "Zhumi calls attention when all sources fail"
        )
        n += check(
            ResetFormatting.requestCount(0, known: false) == "—",
            "unknown request count is not rendered as zero"
        )
        print("presentation model fixtures ok")
        return n
    }

    static func runTaskTests() -> Int {
        var n = 0
        let now = ISO8601Parsing.date(from: "2026-07-27T12:00:00Z")!
        n += check(TitleSanitizer.sanitize("path/x") == "", "sanitize path")

        // Local session fallback: recent mtime + session_index thread_name (Codex Desktop / no CodexBar).
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-island-tasks-\(UUID().uuidString)", isDirectory: true)
        let sessionsDay = tmp
            .appendingPathComponent("sessions/2026/07/27", isDirectory: true)
        try? FileManager.default.createDirectory(at: sessionsDay, withIntermediateDirectories: true)
        let sessionID = "019f9f0a-d585-7e73-a19e-16c5d52d1bed"
        let rollout = sessionsDay.appendingPathComponent(
            "rollout-2026-07-26T23-28-35-\(sessionID).jsonl"
        )
        let metaLine = """
        {"timestamp":"2026-07-26T15:28:39.753Z","type":"session_meta","payload":{"session_id":"\(sessionID)","id":"\(sessionID)","cwd":"/Users/demo/yt-erp","originator":"Codex Desktop"}}\n
        """
        try? metaLine.write(to: rollout, atomically: true, encoding: .utf8)
        let attrs: [FileAttributeKey: Any] = [
            .modificationDate: now.addingTimeInterval(-30)
        ]
        try? FileManager.default.setAttributes(attrs, ofItemAtPath: rollout.path)
        let indexLine = """
        {"id":"\(sessionID)","thread_name":"[yt-erp][PM]","updated_at":"2026-07-27T11:59:00Z"}\n
        """
        try? indexLine.write(
            to: tmp.appendingPathComponent("session_index.jsonl"),
            atomically: true,
            encoding: .utf8
        )
        let (localTasks, localHealth) = TasksCollector.collectFromLocalSessions(
            codexHome: tmp,
            now: now
        )
        n += check(localHealth.status == .ok, "local tasks health")
        n += check(localTasks.count == 1, "local tasks count \(localTasks.count)")
        n += check(localTasks.first?.title == "[yt-erp][PM]", "local task title \(localTasks.first?.title ?? "nil")")
        n += check(localTasks.first?.id == sessionID, "local task id")
        n += check(
            TasksCollector.sessionID(from: rollout) == sessionID,
            "session id from rollout filename"
        )
        // Stale mtime should not count as running.
        try? FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-600)],
            ofItemAtPath: rollout.path
        )
        let (staleTasks, _) = TasksCollector.collectFromLocalSessions(codexHome: tmp, now: now)
        n += check(staleTasks.isEmpty, "stale local session ignored")
        try? FileManager.default.removeItem(at: tmp)

        // Missing CLI falls back to local sessions instead of hard error.
        let (fallbackTasks, fallbackHealth) = TasksCollector.collect(
            codexHome: tmp,
            now: now
        )
        n += check(fallbackHealth.status == .ok, "local session collector ok")
        n += check(fallbackTasks.isEmpty, "empty home yields no tasks")

        print("task fixtures ok")
        return n
    }

    static func runUnifiedSnapshotTests() -> Int {
        var n = 0
        let now = ISO8601Parsing.date(from: "2026-07-27T12:00:00Z")!
        let codexTasks = [
            IslandTask(
                id: "codex-old",
                title: "Codex old",
                startedAt: now.addingTimeInterval(-300),
                lastActivityAt: now.addingTimeInterval(-40),
                source: .codex
            ),
            IslandTask(
                id: "codex-new",
                title: "Codex new",
                startedAt: now.addingTimeInterval(-200),
                lastActivityAt: now.addingTimeInterval(-20),
                source: .codex
            ),
        ]
        let openCodeTasks = [
            IslandTask(
                id: "opencode-newest",
                title: "OpenCode newest",
                startedAt: now.addingTimeInterval(-100),
                lastActivityAt: now.addingTimeInterval(-10),
                source: .opencode
            ),
        ]
        let codex = SourceSnapshot(
            source: .codex,
            rollingUsage: .empty(now: now),
            minuteUsage: [
                MinuteUsagePoint(minuteStart: now, totalTokens: 100),
            ],
            hourSummary: HourUsageSummary(
                totalTokens: 100,
                estimatedUSD: 1,
                costPartial: false
            ),
            usageStatistics: SourceUsageStatistics(
                today: UsageMetrics(
                    freshInputTokens: 20,
                    cacheReadTokens: 80,
                    outputTokens: 20,
                    requestCount: 2,
                    estimatedUSD: 1
                ),
                lastHour: UsageMetrics(
                    freshInputTokens: 20,
                    cacheReadTokens: 80,
                    outputTokens: 20,
                    requestCount: 2,
                    estimatedUSD: 1
                ),
                last24Hours: UsageMetrics(
                    freshInputTokens: 20,
                    cacheReadTokens: 80,
                    outputTokens: 20,
                    requestCount: 2,
                    estimatedUSD: 1
                ),
                lastHourTrend: [
                    UsageTrendPoint(
                        bucketStart: now,
                        metrics: UsageMetrics(
                            freshInputTokens: 20,
                            cacheReadTokens: 80,
                            outputTokens: 20,
                            requestCount: 2,
                            estimatedUSD: 1
                        )
                    ),
                ],
                last24HoursTrend: [
                    UsageTrendPoint(
                        bucketStart: now,
                        metrics: UsageMetrics(
                            freshInputTokens: 20,
                            cacheReadTokens: 80,
                            outputTokens: 20,
                            requestCount: 2,
                            estimatedUSD: 1
                        )
                    ),
                ]
            ),
            tasks: codexTasks
        )
        let opencode = SourceSnapshot(
            source: .opencode,
            rollingUsage: .empty(now: now),
            minuteUsage: [
                MinuteUsagePoint(minuteStart: now, totalTokens: 200),
            ],
            hourSummary: HourUsageSummary(
                totalTokens: 200,
                estimatedUSD: 2,
                costPartial: true
            ),
            usageStatistics: SourceUsageStatistics(
                today: UsageMetrics(
                    freshInputTokens: 10,
                    cacheReadTokens: 10,
                    outputTokens: 10,
                    reasoningTokens: 10,
                    requestCount: 1,
                    estimatedUSD: 2,
                    costPartial: true
                ),
                lastHour: UsageMetrics(
                    freshInputTokens: 10,
                    cacheReadTokens: 10,
                    outputTokens: 10,
                    reasoningTokens: 10,
                    requestCount: 1,
                    estimatedUSD: 2,
                    costPartial: true
                ),
                last24Hours: UsageMetrics(
                    freshInputTokens: 10,
                    cacheReadTokens: 10,
                    outputTokens: 10,
                    reasoningTokens: 10,
                    requestCount: 1,
                    estimatedUSD: 2,
                    costPartial: true
                ),
                lastHourTrend: [
                    UsageTrendPoint(
                        bucketStart: now,
                        metrics: UsageMetrics(
                            freshInputTokens: 10,
                            cacheReadTokens: 10,
                            outputTokens: 10,
                            reasoningTokens: 10,
                            requestCount: 1,
                            estimatedUSD: 2,
                            costPartial: true
                        )
                    ),
                ],
                last24HoursTrend: [
                    UsageTrendPoint(
                        bucketStart: now,
                        metrics: UsageMetrics(
                            freshInputTokens: 10,
                            cacheReadTokens: 10,
                            outputTokens: 10,
                            reasoningTokens: 10,
                            requestCount: 1,
                            estimatedUSD: 2,
                            costPartial: true
                        )
                    ),
                ]
            ),
            tasks: openCodeTasks
        )

        let merged = UnifiedSnapshot.merge(codex: codex, opencode: opencode, now: now)
        n += check(merged.combinedHourSummary.totalTokens == 300, "combined hour tokens")
        n += check(merged.combinedHourSummary.estimatedUSD == 3, "combined hour cost")
        n += check(merged.combinedHourSummary.costPartial, "combined hour partial cost")
        n += check(
            merged.combinedUsageStatistics.today.totalTokens == 160,
            "combined canonical today tokens"
        )
        n += check(
            abs((merged.combinedUsageStatistics.today.cacheHitRate ?? 0) - 0.75) < 0.000_001,
            "combined cache hit rate recomputed from token buckets"
        )
        n += check(
            merged.combinedUsageStatistics.today.requestCount == 3,
            "combined request count"
        )
        n += check(
            merged.combinedUsageStatistics.lastHourTrend.first?.metrics.totalTokens == 160,
            "combined trend metrics"
        )
        n += check(merged.allTasks.first?.id == "opencode-newest", "tasks sorted by latest activity")

        let visible = merged.visibleTasks(limit: 2)
        n += check(visible.count == 2, "visible task limit")
        n += check(Set(visible.map(\.source)) == Set([.codex, .opencode]), "visible tasks balance sources")
        let chartSeries = merged.chartSeries
        n += check(chartSeries.map(\.source) == [.codex, .opencode], "chart series source order")
        n += check(chartSeries.map { $0.points.first?.totalTokens ?? 0 } == [100, 200], "chart series stay separate")

        let grok = SourceSnapshot(
            source: .grok,
            rollingUsage: RollingUsage(
                windowStart: now.addingTimeInterval(-3600),
                windowEnd: now,
                totalTokens: 50,
                estimatedUSD: 0.5
            ),
            tasks: [
                IslandTask(
                    id: "grok-1",
                    title: "grok-task",
                    startedAt: now.addingTimeInterval(-10),
                    lastActivityAt: now.addingTimeInterval(-1),
                    source: .grok
                )
            ]
        )
        let triple = UnifiedSnapshot.merge(codex: codex, opencode: opencode, grok: grok, now: now)
        n += check(triple.sources.count == 3, "three sources merged")
        n += check(triple.sources[.grok] != nil, "grok source present")
        n += check(triple.runningCount == 4, "four running tasks across three sources")
        let tripleVisible = triple.visibleTasks(limit: 3)
        n += check(
            Set(tripleVisible.map(\.source)) == Set([.codex, .opencode, .grok]),
            "visible tasks include grok"
        )
        let failedCodex = SourceSnapshot(
            source: .codex,
            rollingUsage: .empty(now: now.addingTimeInterval(10)),
            usageStatistics: .empty,
            health: [
                CollectorHealth(
                    collector: .tokens,
                    status: .error,
                    checkedAt: now.addingTimeInterval(10),
                    errorCode: .sourceUnavailable
                ),
                CollectorHealth(
                    collector: .tasks,
                    status: .error,
                    checkedAt: now.addingTimeInterval(10),
                    errorCode: .sourceUnavailable
                ),
            ]
        )
        let transientFailure = UnifiedSnapshot.merge(
            codex: failedCodex,
            opencode: opencode,
            now: now.addingTimeInterval(10)
        )
        let retained = transientFailure.retainingSuccessfulData(from: merged)
        n += check(
            retained.sources[.codex]?.usageStatistics.today.totalTokens == 120,
            "transient token failure retains the last successful usage"
        )
        n += check(
            retained.sources[.codex]?.tasks == codexTasks,
            "transient task failure retains the last successful tasks"
        )
        n += check(
            retained.sources[.codex]?.health.first {
                $0.collector == .tokens
            }?.status == .error,
            "retained values still expose current collector failure"
        )

        let opencodeOnlyMerge = UnifiedSnapshot.merge(
            codex: nil,
            opencode: opencode,
            grok: grok,
            now: now
        )
        n += check(opencodeOnlyMerge.sources[.codex] == nil, "merge without codex omits codex")
        n += check(opencodeOnlyMerge.sources.count == 2, "merge without codex has two sources")
        print("unified snapshot fixtures ok")
        return n
    }

    static func runOpenCodePaginationTests() -> Int {
        var n = 0
        let now = ISO8601Parsing.date(from: "2026-07-27T12:00:00Z")!
        let nowMS = Int64(now.timeIntervalSince1970 * 1000)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return check(false, "create OpenCode fixture directory \(error)")
        }
        defer { try? FileManager.default.removeItem(at: directory) }

        let databaseURL = directory.appendingPathComponent("opencode.db")
        var sql = """
        CREATE TABLE session (
          id TEXT PRIMARY KEY,
          parent_id TEXT,
          title TEXT NOT NULL,
          cost REAL DEFAULT 0 NOT NULL,
          tokens_input INTEGER DEFAULT 0 NOT NULL,
          tokens_output INTEGER DEFAULT 0 NOT NULL,
          tokens_reasoning INTEGER DEFAULT 0 NOT NULL,
          tokens_cache_read INTEGER DEFAULT 0 NOT NULL,
          time_created INTEGER NOT NULL
        );
        CREATE TABLE message (
          id TEXT PRIMARY KEY,
          session_id TEXT NOT NULL,
          time_created INTEGER NOT NULL,
          data TEXT NOT NULL
        );
        INSERT INTO session (id, parent_id, title, time_created) VALUES
          ('root', NULL, 'Root task', \(nowMS - 60_000)),
          ('child', 'root', 'Child task', \(nowMS - 55_000));
        BEGIN;
        """
        for index in 0 ..< 5_002 {
            let sessionID = index.isMultiple(of: 2) ? "root" : "child"
            let timestamp = nowMS - 50_000 + Int64(index)
            let json = """
            {"role":"assistant","cost":0.001,"tokens":{"input":1,"output":1,"reasoning":0,"cache":{"read":0,"write":0}},"modelID":"fixture-model","providerID":"fixture-provider","time":{"created":\(timestamp),"completed":\(timestamp + 1)}}
            """
            sql += "INSERT INTO message VALUES ('msg-\(String(format: "%05d", index))','\(sessionID)',\(timestamp),'\(json)');\n"
        }
        sql += "COMMIT;\n"

        do {
            try runSQLite(databaseURL: databaseURL, sql: sql)
        } catch {
            return check(false, "create OpenCode fixture DB \(error)")
        }

        let collector = OpenCodeCollector()
        let initialStarted = Date()
        n += check(collector.openDatabase(userDefinedPath: databaseURL.path), "open paged OpenCode fixture")
        n += check(Date().timeIntervalSince(initialStarted) < 3, "paged OpenCode fixture loads under 3s")
        let initial = collector.snapshot(now: now)
        n += check(collector.events.count == 5_002, "all OpenCode messages loaded \(collector.events.count)")
        n += check(initial.rollingUsage.totalTokens == 10_004, "root and child tokens counted \(initial.rollingUsage.totalTokens)")
        n += check(
            initial.usageStatistics.today.totalTokens == 10_004,
            "OpenCode today uses canonical token buckets"
        )
        n += check(
            initial.usageStatistics.today.requestCount == 5_002,
            "OpenCode assistant messages count as requests"
        )
        n += check(
            initial.usageStatistics.lastHourTrend.count == 60,
            "OpenCode last-hour trend buckets"
        )
        n += check(
            initial.usageStatistics.last24HoursTrend.count == 24,
            "OpenCode last-24h trend buckets"
        )
        n += check(Set(collector.events.map(\.sessionID)) == Set(["root", "child"]), "root and child sessions retained")

        let incrementalTimestamp = nowMS - 500
        let incrementalJSON = """
        {"role":"assistant","cost":0.001,"tokens":{"input":1,"output":1,"reasoning":0,"cache":{"read":0,"write":0}},"modelID":"fixture-model","providerID":"fixture-provider","time":{"created":\(incrementalTimestamp),"completed":\(incrementalTimestamp + 1)}}
        """
        do {
            try runSQLite(
                databaseURL: databaseURL,
                sql: "INSERT INTO message VALUES ('msg-later','child',\(incrementalTimestamp),'\(incrementalJSON)');"
            )
        } catch {
            return check(false, "append OpenCode fixture message \(error)")
        }
        let updated = collector.snapshot(now: now)
        n += check(collector.events.count == 5_003, "incremental OpenCode message loaded once \(collector.events.count)")
        n += check(updated.rollingUsage.totalTokens == 10_006, "incremental child tokens counted \(updated.rollingUsage.totalTokens)")
        print("OpenCode pagination fixtures ok")
        return n
    }

    static func runUsageCoordinatorEnablementTests() async -> Int {
        var n = 0
        n += check(!OpenCodeDefaults.isEnabled(storedValue: nil), "OpenCode defaults disabled")
        n += check(!OpenCodeDefaults.isEnabled(storedValue: false), "OpenCode explicit disable retained")
        let firstUpgrade = OpenCodeDefaults.resolveStartup(
            storedValue: true,
            migrationCompleted: false
        )
        n += check(!firstUpgrade.enabled, "OpenCode upgrade migration disables source once")
        n += check(firstUpgrade.requiresPersistence, "OpenCode upgrade migration persists result")
        let manuallyEnabled = OpenCodeDefaults.resolveStartup(
            storedValue: true,
            migrationCompleted: true
        )
        n += check(manuallyEnabled.enabled, "OpenCode manual enable retained after migration")
        n += check(!manuallyEnabled.requiresPersistence, "completed migration does not overwrite preference")
        n += check(
            !shouldRunOpenCodeLiveSmoke(environment: [:]),
            "OpenCode live smoke disabled by default"
        )
        n += check(
            shouldRunOpenCodeLiveSmoke(
                environment: ["CODEX_ISLAND_RUN_OPENCODE_LIVE": "1"]
            ),
            "OpenCode live smoke requires explicit opt-in"
        )
        n += check(
            !shouldRunLiveSmoke(environment: [:]),
            "environment live smoke disabled by default"
        )
        n += check(
            shouldRunLiveSmoke(environment: ["CODEX_ISLAND_RUN_LIVE": "1"]),
            "environment live smoke requires explicit opt-in"
        )
        let now = ISO8601Parsing.date(from: "2026-07-27T12:00:00Z")!
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let paths = AppPaths(
            codexHome: missing.appendingPathComponent("codex")
        )
        let coordinator = UsageCoordinator(
            paths: paths,
            tokens: TokensCollector(),
            openCodeCollector: OpenCodeCollector(),
            codexEnabled: true,
            openCodeEnabled: false,
            grokEnabled: false
        )

        let disabled = await coordinator.collect(now: now)
        n += check(disabled.sources[.opencode] == nil, "disabled OpenCode source omitted")
        n += check(disabled.sources[.codex] != nil, "Codex remains when enabled")
        n += check(disabled.sources[.grok] == nil, "Grok disabled coordinator omits grok")

        await coordinator.setCodexEnabled(false)
        let allOff = await coordinator.collect(now: now)
        n += check(allOff.sources.isEmpty, "all sources disabled yields empty snapshot")

        await coordinator.setCodexEnabled(true)
        await coordinator.setOpenCodeEnabled(
            true,
            databasePath: missing.appendingPathComponent("missing.db").path
        )
        let enabledMissing = await coordinator.collect(now: now)
        n += check(enabledMissing.sources[.opencode] != nil, "enabled missing OpenCode source retained")
        n += check(
            enabledMissing.sources[.opencode]?.health.contains { $0.status == .error } == true,
            "enabled missing OpenCode source reports health"
        )
        n += check(enabledMissing.sources[.grok] == nil, "Grok disabled coordinator omits grok")

        let mergeDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: mergeDirectory,
                withIntermediateDirectories: true
            )
        } catch {
            return n + check(false, "create OpenCode coordinator fixture directory \(error)")
        }
        defer { try? FileManager.default.removeItem(at: mergeDirectory) }
        let primaryDB = mergeDirectory.appendingPathComponent("primary.db")
        let supplementalDB = mergeDirectory.appendingPathComponent("supplemental.db")
        let aggregateNow = Date()
        let aggregateMS = Int64(aggregateNow.timeIntervalSince1970 * 1_000)
        func fixtureSQL(session: String, message: String) -> String {
            """
            CREATE TABLE session (
              id TEXT PRIMARY KEY, parent_id TEXT, title TEXT NOT NULL,
              cost REAL DEFAULT 0 NOT NULL, tokens_input INTEGER DEFAULT 0 NOT NULL,
              tokens_output INTEGER DEFAULT 0 NOT NULL,
              tokens_reasoning INTEGER DEFAULT 0 NOT NULL,
              tokens_cache_read INTEGER DEFAULT 0 NOT NULL,
              time_created INTEGER NOT NULL
            );
            CREATE TABLE message (
              id TEXT PRIMARY KEY, session_id TEXT NOT NULL,
              time_created INTEGER NOT NULL, data TEXT NOT NULL
            );
            INSERT INTO session (id, title, time_created)
              VALUES ('\(session)', '\(session)', \(aggregateMS - 1_000));
            INSERT INTO message VALUES (
              '\(message)', '\(session)', \(aggregateMS - 500),
              '{"role":"assistant","tokens":{"input":10,"output":2,"reasoning":0,"cache":{"read":0,"write":0}},"modelID":"fixture","providerID":"fixture","time":{"created":\(aggregateMS - 500),"completed":\(aggregateMS - 400)}}'
            );
            """
        }
        do {
            try runSQLite(
                databaseURL: primaryDB,
                sql: fixtureSQL(session: "primary", message: "primary-message")
            )
            try runSQLite(
                databaseURL: supplementalDB,
                sql: fixtureSQL(session: "supplemental", message: "supplemental-message")
            )
        } catch {
            return n + check(false, "create OpenCode coordinator fixtures \(error)")
        }
        let primaryCollector = OpenCodeCollector()
        n += check(
            primaryCollector.openDatabase(userDefinedPath: primaryDB.path),
            "open primary OpenCode coordinator fixture"
        )
        let aggregateCoordinator = UsageCoordinator(
            paths: paths,
            tokens: TokensCollector(),
            openCodeCollector: primaryCollector,
            openCodeEnabled: true,
            grokEnabled: false,
            supplementalOpenCodeCollector: OpenCodeCollector(),
            supplementalOpenCodeDBPath: supplementalDB.path
        )
        let aggregated = await aggregateCoordinator.collect(now: aggregateNow)
        n += check(
            aggregated.sources[.opencode]?.usageStatistics.today.totalTokens == 24,
            "coordinator aggregates shared and isolated OpenCode databases"
        )
        print("usage coordinator enablement fixtures ok")
        return n
    }

    static func runAppVisibleSourceTests() -> Int {
        var n = 0
        n += check(
            UsageSource.allSupported == [.codex, .opencode, .grok],
            "all supported sources are codex, opencode, grok"
        )
        n += check(UsageSource.codex.displayName == "Codex", "Codex display name")
        n += check(UsageSource.opencode.displayName == "OpenCode", "OpenCode display name")
        n += check(UsageSource.grok.displayName == "Grok", "Grok display name")

        let now = ISO8601Parsing.date(from: "2026-07-27T12:00:00Z")!
        let opencodeOnly = SourceSnapshot(
            source: .opencode,
            rollingUsage: RollingUsage(
                windowStart: now.addingTimeInterval(-3600),
                windowEnd: now,
                totalTokens: 42,
                estimatedUSD: 1
            )
        )
        let previous = UnifiedSnapshot.merge(
            codex: SourceSnapshot(
                source: .codex,
                rollingUsage: RollingUsage(
                    windowStart: now.addingTimeInterval(-3600),
                    windowEnd: now,
                    totalTokens: 99,
                    estimatedUSD: 2
                )
            ),
            opencode: opencodeOnly,
            now: now
        )
        let withoutCodex = UnifiedSnapshot.merge(
            codex: nil,
            opencode: opencodeOnly,
            now: now.addingTimeInterval(5)
        )
        n += check(withoutCodex.sources[.codex] == nil, "optional codex merge omits codex")
        n += check(withoutCodex.sources[.opencode] != nil, "optional codex merge keeps opencode")

        let retained = withoutCodex.retainingSuccessfulData(from: previous)
        n += check(
            retained.sources[.codex] == nil,
            "retention does not revive disabled codex from previous"
        )
        n += check(
            retained.sources[.opencode]?.rollingUsage.totalTokens == 42,
            "retention keeps currently enabled sources"
        )
        print("source visibility fixtures ok")
        return n
    }

    static func runGrokTasksTests() -> Int {
        var n = 0
        n += check(GrokDefaults.isEnabled(storedValue: nil), "Grok defaults enabled")
        n += check(!GrokDefaults.isEnabled(storedValue: false), "Grok explicit disable retained")
        n += check(UsageSource.grok.shortLabel == "G", "Grok short label")

        let now = ISO8601Parsing.date(from: "2026-07-28T04:52:12Z")!
        let selfPID = Int(ProcessInfo.processInfo.processIdentifier)
        let json = """
        [{"session_id":"abc-123","pid":\(selfPID),"cwd":"/Users/demo/codex_usage_mac","opened_at":"2026-07-28T04:52:12.611550Z"}]
        """
        let (tasks, health) = GrokTasksCollector.parse(data: Data(json.utf8), now: now)
        n += check(health.status == .ok, "Grok tasks health ok")
        n += check(tasks.count == 1, "Grok alive pid becomes task")
        n += check(tasks.first?.source == .grok, "Grok task source")
        n += check(tasks.first?.title == "codex_usage_mac", "Grok task title from cwd")

        let deadJSON = """
        [{"session_id":"dead","pid":99999999,"cwd":"/tmp/x","opened_at":"2026-07-28T04:52:12Z"}]
        """
        let (deadTasks, _) = GrokTasksCollector.parse(data: Data(deadJSON.utf8), now: now)
        n += check(deadTasks.isEmpty, "dead Grok pid ignored")
        print("Grok task fixtures ok")
        return n
    }

    static func runGrokLocalUsageTests() -> Int {
        var n = 0
        let now = ISO8601Parsing.date(from: "2026-07-29T02:00:00Z")!
        let jsonl = """
        {"ts":"2026-07-29T01:40:30.831Z","src":"shell","sid":"one","msg":"shell.turn.inference_done","ctx":{"prompt_tokens":100,"cached_prompt_tokens":60,"completion_tokens":30,"reasoning_tokens":10}}
        {"ts":"2026-07-29T00:30:00.000Z","src":"shell","sid":"two","msg":"shell.turn.inference_done","ctx":{"prompt_tokens":50,"cached_prompt_tokens":0,"completion_tokens":20,"reasoning_tokens":0}}
        {"ts":"2026-07-27T00:00:00.000Z","src":"shell","sid":"old","msg":"shell.turn.inference_done","ctx":{"prompt_tokens":999,"cached_prompt_tokens":0,"completion_tokens":1,"reasoning_tokens":0}}
        {"ts":"2026-07-29T01:45:00.000Z","src":"shell","msg":"unrelated","ctx":{"prompt_tokens":999}}
        """
        guard let usage = GrokLocalUsageParser.parse(data: Data(jsonl.utf8), now: now) else {
            return check(false, "Grok local usage parses")
        }
        n += check(usage.statistics.today.totalTokens == 200, "Grok local today tokens")
        n += check(usage.statistics.last24Hours.totalTokens == 200, "Grok local 24h tokens")
        n += check(usage.statistics.lastHour.totalTokens == 130, "Grok local hour tokens")
        n += check(usage.statistics.today.freshInputTokens == 90, "Grok fresh prompt tokens")
        n += check(usage.statistics.today.cacheReadTokens == 60, "Grok cached prompt tokens")
        n += check(usage.statistics.today.outputTokens == 40, "Grok output excludes reasoning")
        n += check(usage.statistics.today.reasoningTokens == 10, "Grok reasoning tokens")
        n += check(usage.statistics.today.requestCount == 2, "Grok inference request count")
        n += check(usage.minuteUsage.reduce(0) { $0 + $1.totalTokens } == 130, "Grok minute series")
        print("Grok local usage fixtures ok")
        return n
    }

    static func runSingleInstanceTests() -> Int {
        var n = 0
        let lockURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("instance.lock")
        let first = SingleInstanceGuard.acquire(lockURL: lockURL)
        n += check(first != nil, "first instance acquires lock")
        let second = SingleInstanceGuard.acquire(lockURL: lockURL)
        n += check(second == nil, "second instance is rejected")
        print("single instance fixtures ok")
        return n
    }

    static func runSQLite(databaseURL: URL, sql: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [databaseURL.path]
        let stdin = Pipe()
        process.standardInput = stdin
        try process.run()
        stdin.fileHandleForWriting.write(Data(sql.utf8))
        try stdin.fileHandleForWriting.close()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(
                domain: "CodexIslandSmoke.SQLite",
                code: Int(process.terminationStatus)
            )
        }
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

        let (tasks, tHealth) = TasksCollector.collect(codexHome: paths.codexHome, now: now)
        print("live tasks health=\(tHealth.status.rawValue) running=\(tasks.count) titles=\(tasks.map(\.title))")
        n += check(tHealth.status == .ok, "live local session tasks")

        // Token scan can be heavy; only sample today's folder via a bounded collector call with timeout feel.
        let started = Date()
        let tokens = TokensCollector(indexURL: TokensCollector.defaultIndexURL())
        let hadTokenIndex = tokens.loadedPersistentIndex
        let (usage, minutes, summary, tokHealth) = tokens.collect(codexHome: paths.codexHome, now: now)
        let (sessionQuota, sessionQuotaHealth) = tokens.latestQuota(now: now)
        let elapsed = Date().timeIntervalSince(started)
        let activeMinutes = minutes.filter { $0.totalTokens > 0 }.count
        let sessionQuotaStatus = sessionQuotaHealth?.status.rawValue ?? "missing"
        let sessionQuotaWindows = sessionQuota?.windows.map {
            "\($0.kind.rawValue):\($0.usedPercent)"
        } ?? []
        print(
            "live tokens health=\(tokHealth.status.rawValue) total=\(usage.totalTokens) input=\(usage.inputTokens) cached=\(usage.cachedInputTokens) output=\(usage.outputTokens) cost=\(String(format: "%.6f", usage.estimatedUSD)) hourTotal=\(summary.totalTokens) hour=\(summary.caption) minutePoints=\(minutes.count) activeMinutes=\(activeMinutes) elapsed=\(String(format: "%.1f", elapsed))s"
        )
        print(
            "live session quota health=\(sessionQuotaStatus) windows=\(sessionQuotaWindows)"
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
