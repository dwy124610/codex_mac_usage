import Foundation
import CSQLite

/// Local OpenCode Go (Zen) quota collector.
///
/// Mirrors CodexBar's `OpenCodeGoLocalUsageReader`: quota percentages are derived
/// from the cost of `opencode-go` assistant messages stored in the local
/// `opencode.db`, compared against the fixed plan limits (5h: $12, weekly: $30).
/// No network and no external CLI are involved.
public actor OpenCodeQuotaCollector {
    public static let freshness: TimeInterval = 15 * 60
    private static let refreshInterval: TimeInterval = 60
    private static let fiveHours: TimeInterval = 5 * 60 * 60
    private static let week: TimeInterval = 7 * 24 * 60 * 60
    /// OpenCode Go plan limits in USD (same values CodexBar uses).
    private static let limits = (session: 12.0, weekly: 30.0)

    private struct CostRow: Sendable {
        var createdMs: Int64
        var cost: Double
    }

    private var databaseURL: URL?
    private let authURL: URL
    private var cached: (QuotaSnapshot, CollectorHealth)?
    private var lastAttemptAt: Date?

    public init(
        databaseURL: URL? = nil,
        authURL: URL = OpenCodeQuotaCollector.defaultAuthURL()
    ) {
        self.databaseURL = databaseURL
        self.authURL = authURL
    }

    public static func defaultAuthURL(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        homeDirectory
            .appendingPathComponent(".local", isDirectory: true)
            .appendingPathComponent("share", isDirectory: true)
            .appendingPathComponent("opencode", isDirectory: true)
            .appendingPathComponent("auth.json")
    }

    public func setDatabaseURL(_ url: URL?) {
        guard databaseURL?.path != url?.path else { return }
        databaseURL = url
        cached = nil
        lastAttemptAt = nil
    }

    public func collect(now: Date = Date()) async -> (QuotaSnapshot, CollectorHealth) {
        if
            let cached,
            let lastAttemptAt,
            now.timeIntervalSince(lastAttemptAt) < Self.refreshInterval
        {
            return cached
        }

        lastAttemptAt = now
        let databaseURL = databaseURL
        let authURL = authURL
        let collected = await Task.detached(priority: .utility) {
            Self.read(databaseURL: databaseURL, authURL: authURL, now: now)
        }.value
        cached = collected
        return collected
    }

    // MARK: - Read

    private static func read(
        databaseURL: URL?,
        authURL: URL,
        now: Date
    ) -> (QuotaSnapshot, CollectorHealth) {
        guard let databaseURL else {
            return unavailable(now: now)
        }
        guard FileManager.default.isReadableFile(atPath: databaseURL.path) else {
            return unavailable(now: now)
        }

        do {
            let rows = try readRows(databaseURL: databaseURL)
            guard hasAuthKey(at: authURL) || !rows.isEmpty else {
                return unavailable(now: now)
            }
            guard !rows.isEmpty else {
                return unavailable(now: now)
            }
            return snapshot(rows: rows, now: now)
        } catch {
            return unavailable(now: now)
        }
    }

    private static func unavailable(now: Date) -> (QuotaSnapshot, CollectorHealth) {
        (
            QuotaSnapshot(),
            CollectorHealth(
                collector: .quota,
                status: .error,
                checkedAt: now,
                errorCode: .sourceUnavailable
            )
        )
    }

    private static func readRows(databaseURL: URL) throws -> [CostRow] {
        do {
            return try readRows(databaseURL: databaseURL, immutable: false)
        } catch let failure as SQLiteFailure {
            // A clean WAL shutdown can remove both sidecars while leaving the database
            // header in WAL mode. Immutable mode reads that idle main file without
            // recreating sidecars; active WALs stay on the normal path.
            guard failure.code == SQLITE_CANTOPEN, walSidecarsAreMissing(databaseURL: databaseURL) else {
                throw failure
            }
            return try readRows(databaseURL: databaseURL, immutable: true)
        }
    }

    private static func readRows(databaseURL: URL, immutable: Bool) throws -> [CostRow] {
        var db: OpaquePointer?
        let filename = immutable
            ? "\(databaseURL.absoluteURL.absoluteString)?immutable=1"
            : databaseURL.path
        let flags = immutable
            ? SQLITE_OPEN_READONLY | SQLITE_OPEN_URI
            : SQLITE_OPEN_READONLY
        let openResult = sqlite3_open_v2(filename, &db, flags, nil)
        guard openResult == SQLITE_OK else {
            let failure = sqliteFailure(db: db, resultCode: openResult)
            sqlite3_close(db)
            throw failure
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 250)

        let sql = try hasTable(named: "part", db: db)
            ? messageAndPartUsageSQL
            : messageUsageSQL

        var stmt: OpaquePointer?
        let prepareResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard prepareResult == SQLITE_OK else {
            throw sqliteFailure(db: db, resultCode: prepareResult)
        }
        defer { sqlite3_finalize(stmt) }

        var rows: [CostRow] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else {
                throw sqliteFailure(db: db, resultCode: step)
            }
            let createdMs = sqlite3_column_int64(stmt, 0)
            let cost = sqlite3_column_double(stmt, 1)
            guard createdMs > 0, cost >= 0, cost.isFinite else { continue }
            rows.append(CostRow(createdMs: createdMs, cost: cost))
        }
        return rows
    }

    private static func walSidecarsAreMissing(databaseURL: URL) -> Bool {
        !FileManager.default.fileExists(atPath: databaseURL.path + "-wal") &&
            !FileManager.default.fileExists(atPath: databaseURL.path + "-shm")
    }

    private static func hasTable(named name: String, db: OpaquePointer?) throws -> Bool {
        var stmt: OpaquePointer?
        let prepareResult = sqlite3_prepare_v2(
            db,
            "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ? LIMIT 1",
            -1,
            &stmt,
            nil
        )
        guard prepareResult == SQLITE_OK else {
            throw sqliteFailure(db: db, resultCode: prepareResult)
        }
        defer { sqlite3_finalize(stmt) }

        // SQLITE_TRANSIENT copies the bound string — the Swift temporary backing
        // the C pointer is gone before sqlite3_step reads it.
        sqlite3_bind_text(stmt, 1, name, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        let step = sqlite3_step(stmt)
        if step == SQLITE_ROW { return true }
        guard step == SQLITE_DONE else { throw sqliteFailure(db: db, resultCode: step) }
        return false
    }

    private static func sqliteFailure(db: OpaquePointer?, resultCode: Int32) -> SQLiteFailure {
        SQLiteFailure(
            code: db.map { sqlite3_errcode($0) } ?? resultCode,
            message: db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
        )
    }

    private static let messageUsageSQL = """
        SELECT
          CAST(COALESCE(json_extract(data, '$.time.created'), time_created) AS INTEGER) AS createdMs,
          CAST(json_extract(data, '$.cost') AS REAL) AS cost
        FROM message
        WHERE json_valid(data)
          AND json_extract(data, '$.providerID') = 'opencode-go'
          AND json_extract(data, '$.role') = 'assistant'
          AND json_type(data, '$.cost') IN ('integer', 'real')
        """

    private static let messageAndPartUsageSQL = """
        WITH provider_messages AS (
          SELECT
            id AS messageID,
            CAST(COALESCE(json_extract(data, '$.time.created'), time_created) AS INTEGER) AS createdMs,
            CAST(json_extract(data, '$.cost') AS REAL) AS cost,
            json_type(data, '$.cost') IN ('integer', 'real') AS hasCost
          FROM message
          WHERE json_valid(data)
            AND json_extract(data, '$.providerID') = 'opencode-go'
            AND json_extract(data, '$.role') = 'assistant'
        )
        SELECT
          CAST(COALESCE(json_extract(p.data, '$.time.created'), p.time_created, m.createdMs) AS INTEGER)
            AS createdMs,
          CAST(json_extract(p.data, '$.cost') AS REAL) AS cost
        FROM part p
        JOIN provider_messages m ON m.messageID = p.message_id
        WHERE json_valid(p.data)
          AND json_extract(p.data, '$.type') = 'step-finish'
          AND json_type(p.data, '$.cost') IN ('integer', 'real')
        UNION ALL
        SELECT createdMs, cost
        FROM provider_messages m
        WHERE hasCost
          AND NOT EXISTS (
            SELECT 1
            FROM part p
            WHERE p.message_id = m.messageID
              AND json_valid(p.data)
              AND json_extract(p.data, '$.type') = 'step-finish'
              AND json_type(p.data, '$.cost') IN ('integer', 'real')
          )
        """

    private struct SQLiteFailure: Error {
        let code: Int32
        let message: String
    }

    private static func hasAuthKey(at url: URL) -> Bool {
        guard
            let data = try? Data(contentsOf: url),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let entry = object["opencode-go"] as? [String: Any],
            let key = entry["key"] as? String
        else {
            return false
        }
        return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Windows

    private static func snapshot(rows: [CostRow], now: Date) -> (QuotaSnapshot, CollectorHealth) {
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        let sessionStartMs = nowMs - Int64(fiveHours * 1000)
        let (weekStartMs, weekEndMs) = utcWeekBounds(now: now)

        var sessionCost = 0.0
        var weeklyCost = 0.0
        var oldestSessionMs: Int64?
        for row in rows {
            if row.createdMs >= sessionStartMs, row.createdMs < nowMs {
                sessionCost += row.cost
                if oldestSessionMs.map({ row.createdMs < $0 }) ?? true {
                    oldestSessionMs = row.createdMs
                }
            }
            if row.createdMs >= weekStartMs, row.createdMs < weekEndMs {
                weeklyCost += row.cost
            }
        }

        let sessionReset = oldestSessionMs
            .map { Date(timeIntervalSince1970: TimeInterval($0 + Int64(fiveHours * 1000)) / 1000) }
            ?? now.addingTimeInterval(fiveHours)
        let weeklyReset = Date(timeIntervalSince1970: TimeInterval(weekEndMs) / 1000)

        let windows = [
            QuotaWindow(
                kind: .fiveHour,
                usedPercent: percent(used: sessionCost, limit: limits.session),
                resetsAt: sessionReset
            ),
            QuotaWindow(
                kind: .weekly,
                usedPercent: percent(used: weeklyCost, limit: limits.weekly),
                resetsAt: weeklyReset
            ),
        ]
        return (
            QuotaSnapshot(windows: windows),
            CollectorHealth(collector: .quota, status: .ok, checkedAt: now)
        )
    }

    private static func percent(used: Double, limit: Double) -> Double {
        guard used.isFinite, limit > 0 else { return 0 }
        let value = max(0, min(100, used / limit * 100))
        return (value * 10).rounded() / 10
    }

    /// UTC ISO week bounds: Monday 00:00 UTC to next Monday 00:00 UTC.
    private static func utcWeekBounds(now: Date) -> (startMs: Int64, endMs: Int64) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? TimeZone.current
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)
        let start = calendar.date(from: components) ?? now
        let end = calendar.date(byAdding: .weekOfYear, value: 1, to: start) ?? start
        return (
            Int64(start.timeIntervalSince1970 * 1000),
            Int64(end.timeIntervalSince1970 * 1000)
        )
    }
}
