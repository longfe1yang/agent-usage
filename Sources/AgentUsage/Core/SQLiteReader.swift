import Foundation
import SQLite3

public enum SQLiteValue: Sendable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)

    public var int64Value: Int64? {
        switch self {
        case .integer(let v): return v
        case .real(let v): return Int64(v)
        case .text(let s): return Int64(s)
        default: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .real(let v): return v
        case .integer(let v): return Double(v)
        case .text(let s): return Double(s)
        default: return nil
        }
    }

    public var stringValue: String? {
        switch self {
        case .text(let s): return s
        default: return nil
        }
    }

    public var dataValue: Data? {
        switch self {
        case .blob(let d): return d
        default: return nil
        }
    }
}

public enum SQLiteReaderError: Error, Sendable {
    case openFailed(String)
    case prepareFailed(String)
    case stepFailed(String)
}

public final class SQLiteReader {
    private var db: OpaquePointer?

    /// Opens a SQLite database strictly in read-only mode.
    /// When `immutable` is true, appends `?mode=ro&immutable=1` so live WAL databases
    /// owned by running Agents can be read safely without acquiring any locks.
    public init(path: String, immutable: Bool = true) throws {
        let escaped = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        let uri = immutable ? "file:\(escaped)?mode=ro&immutable=1" : "file:\(escaped)?mode=ro"
        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(uri, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
        if rc != SQLITE_OK {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite error \(rc)"
            if let h = handle { sqlite3_close(h) }
            throw SQLiteReaderError.openFailed(msg)
        }
        self.db = handle
        if !immutable { sqlite3_busy_timeout(handle, 250) }
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    public func query(_ sql: String) throws -> [[SQLiteValue]] {
        guard let db else { return [] }
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            let msg = String(cString: sqlite3_errmsg(db))
            throw SQLiteReaderError.prepareFailed(msg)
        }
        defer { sqlite3_finalize(stmt) }

        let colCount = Int(sqlite3_column_count(stmt))
        var rows: [[SQLiteValue]] = []
        var step = sqlite3_step(stmt)
        while step == SQLITE_ROW {
            var row: [SQLiteValue] = []
            row.reserveCapacity(colCount)
            for idx in 0..<colCount {
                let cIdx = Int32(idx)
                switch sqlite3_column_type(stmt, cIdx) {
                case SQLITE_INTEGER:
                    row.append(.integer(sqlite3_column_int64(stmt, cIdx)))
                case SQLITE_FLOAT:
                    row.append(.real(sqlite3_column_double(stmt, cIdx)))
                case SQLITE_TEXT:
                    if let ptr = sqlite3_column_text(stmt, cIdx) {
                        row.append(.text(String(cString: ptr)))
                    } else {
                        row.append(.null)
                    }
                case SQLITE_BLOB:
                    let len = Int(sqlite3_column_bytes(stmt, cIdx))
                    if len > 0, let ptr = sqlite3_column_blob(stmt, cIdx) {
                        row.append(.blob(Data(bytes: ptr, count: len)))
                    } else {
                        row.append(.blob(Data()))
                    }
                default:
                    row.append(.null)
                }
            }
            rows.append(row)
            step = sqlite3_step(stmt)
        }
        guard step == SQLITE_DONE else { throw SQLiteReaderError.stepFailed(String(cString: sqlite3_errmsg(db))) }
        return rows
    }
}
