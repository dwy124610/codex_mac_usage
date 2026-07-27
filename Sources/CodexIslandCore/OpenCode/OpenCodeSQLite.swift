import Foundation
import CSQLite

public final class OpenCodeSQLite: @unchecked Sendable {
    public private(set) var db: OpaquePointer?
    public private(set) var schema: OpenCodeSchemaInfo = .unsupported
    public private(set) var dbURL: URL?
    private let queue: DispatchQueue

    public init(queue: DispatchQueue = DispatchQueue(label: "opencode.sqlite", qos: .utility)) {
        self.queue = queue
    }

    deinit {
        close()
    }

    public func open(url: URL) -> Bool {
        close()
        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(
            url.path,
            &handle,
            SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX,
            nil
        )
        guard rc == SQLITE_OK, let handle else {
            db = nil
            dbURL = nil
            schema = .unsupported
            return false
        }
        db = handle
        dbURL = url
        applyPragmas()
        schema = OpenCodeSchema.probe(db: handle)
        return true
    }

    public func close() {
        guard let db else { return }
        sqlite3_close(db)
        self.db = nil
        dbURL = nil
        schema = .unsupported
    }

    public func reconnectIfNeeded(url: URL) -> Bool {
        if dbURL?.path != url.path {
            return open(url: url)
        }
        return db != nil
    }

    private func applyPragmas() {
        guard db != nil else { return }
        _ = exec("PRAGMA query_only = ON")
        _ = exec("PRAGMA busy_timeout = 250")
    }

    private func exec(_ sql: String) -> Bool {
        guard let db else { return false }
        var err: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &err)
        if rc != SQLITE_OK {
            if let err { sqlite3_free(err) }
            return false
        }
        return true
    }

    public func queryRecentAssistantMessages(since timeCreatedMS: Int64, limit: Int32 = 2000) -> [(id: String, sessionID: String, timeCreated: Int64, dataJSON: String, title: String)] {
        guard let db, schema.level >= .v2 else { return [] }
        let sql = """
        SELECT sm.id, sm.session_id, sm.time_created, sm.data, COALESCE(s.title, '')
        FROM session_message sm
        JOIN session s ON s.id = sm.session_id
        WHERE sm.type = 'assistant'
          AND sm.time_created >= ?
        ORDER BY sm.time_created ASC, sm.id ASC
        LIMIT ?
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, timeCreatedMS)
        sqlite3_bind_int(stmt, 2, limit)
        var rows: [(String, String, Int64, String, String)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = cstr(at: stmt, idx: 0)
            let sid = cstr(at: stmt, idx: 1)
            let ts = sqlite3_column_int64(stmt, 2)
            let data = cstr(at: stmt, idx: 3)
            let title = cstr(at: stmt, idx: 4)
            rows.append((id, sid, ts, data, title))
        }
        return rows
    }

    public func queryIncrementalMessages(since timeCreatedMS: Int64, afterID id: String, limit: Int32 = 2000) -> [(id: String, sessionID: String, timeCreated: Int64, dataJSON: String)] {
        guard let db, schema.level >= .v2 else { return [] }
        let sql = """
        SELECT id, session_id, time_created, data
        FROM session_message
        WHERE type = 'assistant'
          AND (time_created > ? OR (time_created = ? AND id > ?))
        ORDER BY time_created ASC, id ASC
        LIMIT ?
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, timeCreatedMS)
        sqlite3_bind_int64(stmt, 2, timeCreatedMS)
        sqlite3_bind_text(stmt, 3, (id as NSString).utf8String, -1, nil)
        sqlite3_bind_int(stmt, 4, limit)
        var rows: [(String, String, Int64, String)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let msgID = cstr(at: stmt, idx: 0)
            let sid = cstr(at: stmt, idx: 1)
            let ts = sqlite3_column_int64(stmt, 2)
            let data = cstr(at: stmt, idx: 3)
            rows.append((msgID, sid, ts, data))
        }
        return rows
    }

    public func querySessionCosts(since timeCreatedMS: Int64) -> [(id: String, cost: Double, tokensInput: Int64, tokensOutput: Int64)] {
        guard let db, schema.level >= .summaryOnly else { return [] }
        let sql = """
        SELECT id, COALESCE(cost, 0), COALESCE(tokens_input, 0), COALESCE(tokens_output, 0)
        FROM session
        WHERE time_created >= ?
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, timeCreatedMS)
        var rows: [(String, Double, Int64, Int64)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = cstr(at: stmt, idx: 0)
            let cost = sqlite3_column_double(stmt, 1)
            let input = sqlite3_column_int64(stmt, 2)
            let output = sqlite3_column_int64(stmt, 3)
            rows.append((id, cost, input, output))
        }
        return rows
    }

    public func queryRunningCandidates(now: Date, activeWindow: TimeInterval = 120) -> [(messageID: String, sessionID: String, timeCreated: Int64, dataJSON: String)] {
        guard let db, schema.level >= .v2 else { return [] }
        let cutoff = Int64((now.timeIntervalSince1970 - activeWindow) * 1000)
        let sql = """
        SELECT sm.id, sm.session_id, sm.time_created, sm.data
        FROM session_message sm
        WHERE sm.type = 'assistant'
          AND sm.time_created >= ?
          AND (json_extract(sm.data, '$.time.completed') IS NULL
               OR json_extract(sm.data, '$.time.completed') = '')
        ORDER BY sm.time_created DESC
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, cutoff)
        var rows: [(String, String, Int64, String)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let mid = cstr(at: stmt, idx: 0)
            let sid = cstr(at: stmt, idx: 1)
            let ts = sqlite3_column_int64(stmt, 2)
            let data = cstr(at: stmt, idx: 3)
            rows.append((mid, sid, ts, data))
        }
        return rows
    }

    private func cstr(at stmt: OpaquePointer, idx: Int32) -> String {
        if let c = sqlite3_column_text(stmt, idx) {
            return String(cString: c)
        }
        return ""
    }
}
