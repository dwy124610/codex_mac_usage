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
        guard schema.level >= .summaryOnly else {
            close()
            return false
        }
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

    // MARK: - v2: session_message (newer schema)

    public func queryRecentAssistantMessages(
        since timeCreatedMS: Int64,
        afterID id: String = "",
        limit: Int32 = 2_000
    ) -> [(id: String, sessionID: String, timeCreated: Int64, dataJSON: String, title: String)] {
        guard schema.level >= .v2 else { return [] }
        let sql = """
        SELECT sm.id, sm.session_id, sm.time_created, sm.data, COALESCE(s.title, '')
        FROM session_message sm
        JOIN session s ON s.id = sm.session_id
        WHERE sm.type = 'assistant'
          AND (sm.time_created > ? OR (sm.time_created = ? AND sm.id > ?))
        ORDER BY sm.time_created ASC, sm.id ASC
        LIMIT ?
        """
        return queryRows(sql, bind: { stmt in
            sqlite3_bind_int64(stmt, 1, timeCreatedMS)
            sqlite3_bind_int64(stmt, 2, timeCreatedMS)
            sqlite3_bind_text(stmt, 3, (id as NSString).utf8String, -1, nil)
            sqlite3_bind_int(stmt, 4, limit)
        }, extract: { stmt, _ in
            let id = cstr(at: stmt, idx: 0)
            let sid = cstr(at: stmt, idx: 1)
            let ts = sqlite3_column_int64(stmt, 2)
            let data = cstr(at: stmt, idx: 3)
            let title = cstr(at: stmt, idx: 4)
            return (id, sid, ts, data, title)
        })
    }

    public func queryIncrementalMessages(since timeCreatedMS: Int64, afterID id: String, limit: Int32 = 2000) -> [(id: String, sessionID: String, timeCreated: Int64, dataJSON: String)] {
        guard schema.level >= .v2 else { return [] }
        let sql = """
        SELECT id, session_id, time_created, data
        FROM session_message
        WHERE type = 'assistant'
          AND (time_created > ? OR (time_created = ? AND id > ?))
        ORDER BY time_created ASC, id ASC
        LIMIT ?
        """
        return queryRows(sql, bind: { stmt in
            sqlite3_bind_int64(stmt, 1, timeCreatedMS)
            sqlite3_bind_int64(stmt, 2, timeCreatedMS)
            sqlite3_bind_text(stmt, 3, (id as NSString).utf8String, -1, nil)
            sqlite3_bind_int(stmt, 4, limit)
        }, extract: { stmt, _ in
            let msgID = cstr(at: stmt, idx: 0)
            let sid = cstr(at: stmt, idx: 1)
            let ts = sqlite3_column_int64(stmt, 2)
            let data = cstr(at: stmt, idx: 3)
            return (msgID, sid, ts, data)
        })
    }

    // MARK: - v1: message table

    public func queryRecentMessagesV1(
        since timeCreatedMS: Int64,
        afterID id: String = "",
        limit: Int32 = 2_000
    ) -> [(id: String, sessionID: String, timeCreated: Int64, dataJSON: String, title: String)] {
        guard schema.level >= .v1 else { return [] }
        let sql = """
        SELECT m.id, m.session_id, m.time_created, m.data, COALESCE(s.title, '')
        FROM message m
        JOIN session s ON s.id = m.session_id
        WHERE json_extract(m.data, '$.role') = 'assistant'
          AND (m.time_created > ? OR (m.time_created = ? AND m.id > ?))
        ORDER BY m.time_created ASC, m.id ASC
        LIMIT ?
        """
        return queryRows(sql, bind: { stmt in
            sqlite3_bind_int64(stmt, 1, timeCreatedMS)
            sqlite3_bind_int64(stmt, 2, timeCreatedMS)
            sqlite3_bind_text(stmt, 3, (id as NSString).utf8String, -1, nil)
            sqlite3_bind_int(stmt, 4, limit)
        }, extract: { stmt, _ in
            let id = cstr(at: stmt, idx: 0)
            let sid = cstr(at: stmt, idx: 1)
            let ts = sqlite3_column_int64(stmt, 2)
            let data = cstr(at: stmt, idx: 3)
            let title = cstr(at: stmt, idx: 4)
            return (id, sid, ts, data, title)
        })
    }

    public func queryIncrementalMessagesV1(since timeCreatedMS: Int64, afterID id: String, limit: Int32 = 2000) -> [(id: String, sessionID: String, timeCreated: Int64, dataJSON: String)] {
        guard schema.level >= .v1 else { return [] }
        let sql = """
        SELECT id, session_id, time_created, data
        FROM message
        WHERE json_extract(data, '$.role') = 'assistant'
          AND (time_created > ? OR (time_created = ? AND id > ?))
        ORDER BY time_created ASC, id ASC
        LIMIT ?
        """
        return queryRows(sql, bind: { stmt in
            sqlite3_bind_int64(stmt, 1, timeCreatedMS)
            sqlite3_bind_int64(stmt, 2, timeCreatedMS)
            sqlite3_bind_text(stmt, 3, (id as NSString).utf8String, -1, nil)
            sqlite3_bind_int(stmt, 4, limit)
        }, extract: { stmt, _ in
            let msgID = cstr(at: stmt, idx: 0)
            let sid = cstr(at: stmt, idx: 1)
            let ts = sqlite3_column_int64(stmt, 2)
            let data = cstr(at: stmt, idx: 3)
            return (msgID, sid, ts, data)
        })
    }

    public func queryRunningCandidatesV1(now: Date, activeWindow: TimeInterval = 120) -> [(messageID: String, sessionID: String, timeCreated: Int64, dataJSON: String)] {
        guard schema.level >= .v1 else { return [] }
        let cutoff = Int64((now.timeIntervalSince1970 - activeWindow) * 1000)
        let sql = """
        SELECT m.id, m.session_id, m.time_created, m.data
        FROM message m
        WHERE json_extract(m.data, '$.role') = 'assistant'
          AND m.time_created >= ?
          AND (json_extract(m.data, '$.time.completed') IS NULL
               OR json_extract(m.data, '$.time.completed') = '')
        ORDER BY m.time_created DESC
        """
        return queryRows(sql, bind: { stmt in
            sqlite3_bind_int64(stmt, 1, cutoff)
        }, extract: { stmt, _ in
            let mid = cstr(at: stmt, idx: 0)
            let sid = cstr(at: stmt, idx: 1)
            let ts = sqlite3_column_int64(stmt, 2)
            let data = cstr(at: stmt, idx: 3)
            return (mid, sid, ts, data)
        })
    }

    public func queryRunningCandidatesV2(now: Date, activeWindow: TimeInterval = 120) -> [(messageID: String, sessionID: String, timeCreated: Int64, dataJSON: String)] {
        guard schema.level >= .v2 else { return [] }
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
        return queryRows(sql, bind: { stmt in
            sqlite3_bind_int64(stmt, 1, cutoff)
        }, extract: { stmt, _ in
            let mid = cstr(at: stmt, idx: 0)
            let sid = cstr(at: stmt, idx: 1)
            let ts = sqlite3_column_int64(stmt, 2)
            let data = cstr(at: stmt, idx: 3)
            return (mid, sid, ts, data)
        })
    }

    // MARK: - Session cumulative (works on all levels)

    public func querySessionSummaries(since timeCreatedMS: Int64) -> [(id: String, title: String, cost: Double, tokensInput: Int64, tokensOutput: Int64, tokensReasoning: Int64, tokensCacheRead: Int64, timeCreated: Int64)] {
        guard schema.level >= .summaryOnly else { return [] }
        let sql = """
        SELECT id, COALESCE(title, ''), COALESCE(cost, 0),
               COALESCE(tokens_input, 0), COALESCE(tokens_output, 0),
               COALESCE(tokens_reasoning, 0), COALESCE(tokens_cache_read, 0),
               time_created
        FROM session
        WHERE time_created >= ?
        ORDER BY time_created ASC
        """
        return queryRows(sql, bind: { stmt in
            sqlite3_bind_int64(stmt, 1, timeCreatedMS)
        }, extract: { stmt, _ in
            let id = cstr(at: stmt, idx: 0)
            let title = cstr(at: stmt, idx: 1)
            let cost = sqlite3_column_double(stmt, 2)
            let ti = sqlite3_column_int64(stmt, 3)
            let to = sqlite3_column_int64(stmt, 4)
            let tr = sqlite3_column_int64(stmt, 5)
            let tcr = sqlite3_column_int64(stmt, 6)
            let ts = sqlite3_column_int64(stmt, 7)
            return (id, title, cost, ti, to, tr, tcr, ts)
        })
    }

    // MARK: - Helpers

    private func queryRows<T>(_ sql: String, bind: (OpaquePointer) -> Void, extract: (OpaquePointer, Int) -> T?) -> [T] {
        guard let db else { return [] }
        var stmt: OpaquePointer?
        let prepareResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard prepareResult == SQLITE_OK, let stmt else {
            if let stmt {
                sqlite3_finalize(stmt)
            }
            invalidateConnectionIfTerminalError(prepareResult)
            return []
        }
        bind(stmt)
        var results: [T] = []
        var idx = 0
        var stepResult = sqlite3_step(stmt)
        while stepResult == SQLITE_ROW {
            if let row = extract(stmt, idx) {
                results.append(row)
            }
            idx += 1
            stepResult = sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
        if stepResult != SQLITE_DONE {
            invalidateConnectionIfTerminalError(stepResult)
        }
        return results
    }

    private func invalidateConnectionIfTerminalError(_ result: Int32) {
        let primaryResult = result & 0xff
        guard
            primaryResult == SQLITE_CORRUPT
                || primaryResult == SQLITE_NOTADB
                || primaryResult == SQLITE_IOERR
        else { return }
        close()
    }

    private func cstr(at stmt: OpaquePointer, idx: Int32) -> String {
        if let c = sqlite3_column_text(stmt, idx) {
            return String(cString: c)
        }
        return ""
    }
}
