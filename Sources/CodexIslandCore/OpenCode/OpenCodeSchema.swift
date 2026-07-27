import Foundation
import CSQLite

public enum SchemaLevel: String, Sendable, Comparable {
    case unsupported
    case summaryOnly
    case v1
    case v2

    public static func < (lhs: SchemaLevel, rhs: SchemaLevel) -> Bool {
        let order: [SchemaLevel] = [.unsupported, .summaryOnly, .v1, .v2]
        guard
            let li = order.firstIndex(of: lhs),
            let ri = order.firstIndex(of: rhs)
        else { return false }
        return li < ri
    }
}

public struct OpenCodeSchemaInfo: Equatable, Sendable {
    public var level: SchemaLevel
    public var hasSessionMessage: Bool
    public var hasMessage: Bool
    public var hasPart: Bool
    public var sessionColumns: [String]
    public var sessionMessageColumns: [String]
    public var sessionMessageRowCount: Int64

    public static let unsupported = OpenCodeSchemaInfo(
        level: .unsupported,
        hasSessionMessage: false,
        hasMessage: false,
        hasPart: false,
        sessionColumns: [],
        sessionMessageColumns: [],
        sessionMessageRowCount: 0
    )
}

public enum OpenCodeSchema {
    public static func probe(db: OpaquePointer) -> OpenCodeSchemaInfo {
        let tables = queryTables(db: db)
        let hasSM = tables.contains("session_message")
        let hasM = tables.contains("message")
        let hasP = tables.contains("part")
        let hasS = tables.contains("session")

        guard hasS else { return .unsupported }

        let sessionCols = pragmaTableInfo(db: db, table: "session")
        let smCols = hasSM ? pragmaTableInfo(db: db, table: "session_message") : []
        let smCount = hasSM ? tableRowCount(db: db, table: "session_message") : 0

        let hasSessionCostCol = sessionCols.contains("cost")
        let hasSessionTokens = sessionCols.contains("tokens_input")

        if hasSM && smCols.contains("type") && smCount > 0 {
            return OpenCodeSchemaInfo(
                level: .v2,
                hasSessionMessage: true,
                hasMessage: hasM,
                hasPart: hasP,
                sessionColumns: sessionCols,
                sessionMessageColumns: smCols,
                sessionMessageRowCount: smCount
            )
        }
        if hasM {
            return OpenCodeSchemaInfo(
                level: .v1,
                hasSessionMessage: false,
                hasMessage: true,
                hasPart: hasP,
                sessionColumns: sessionCols,
                sessionMessageColumns: [],
                sessionMessageRowCount: 0
            )
        }
        if hasSessionCostCol || hasSessionTokens {
            return OpenCodeSchemaInfo(
                level: .summaryOnly,
                hasSessionMessage: false,
                hasMessage: false,
                hasPart: false,
                sessionColumns: sessionCols,
                sessionMessageColumns: [],
                sessionMessageRowCount: 0
            )
        }
        return .unsupported
    }

    static func queryTables(db: OpaquePointer) -> [String] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master WHERE type = 'table'", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        var names: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let cstr = sqlite3_column_text(stmt, 0) {
                names.append(String(cString: cstr))
            }
        }
        return names
    }

    static func pragmaTableInfo(db: OpaquePointer, table: String) -> [String] {
        let sql = "PRAGMA table_info(\(table))"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        var cols: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let cstr = sqlite3_column_text(stmt, 1) {
                cols.append(String(cString: cstr))
            }
        }
        return cols
    }

    static func tableRowCount(db: OpaquePointer, table: String) -> Int64 {
        let sql = "SELECT count(*) FROM \(table)"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return 0 }
        defer { sqlite3_finalize(stmt) }
        if sqlite3_step(stmt) == SQLITE_ROW {
            return sqlite3_column_int64(stmt, 0)
        }
        return 0
    }
}
