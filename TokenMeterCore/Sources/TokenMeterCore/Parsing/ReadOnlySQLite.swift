import Foundation
import SQLite3

/// Opens other tools' SQLite databases strictly read-only. Token Meter never
/// writes to them, and never leaves files behind beside them.
enum ReadOnlySQLite {
    /// A database whose owner is not running has no `-wal` file, and SQLite cannot
    /// open such a file read-only without creating a `-shm` beside it, so those are
    /// opened `immutable` instead. With a `-wal` present the owner is live, and a
    /// plain read-only open sees its latest commits.
    static func open(_ url: URL) throws -> OpaquePointer {
        let walExists = FileManager.default.fileExists(atPath: url.path + "-wal")
        var uri = url.absoluteString + "?mode=ro"
        if !walExists { uri += "&immutable=1" }

        var db: OpaquePointer?
        let rc = sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX, nil)
        guard rc == SQLITE_OK, let db else {
            if let db { sqlite3_close_v2(db) }
            throw UsageProviderError.decodingFailed("Could not open \(url.lastPathComponent) (SQLite \(rc))")
        }
        sqlite3_busy_timeout(db, 1_000)
        return db
    }

    static func query(
        _ db: OpaquePointer,
        _ sql: String,
        bindings: [Int64] = [],
        row: (OpaquePointer) -> Void
    ) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            let message = String(cString: sqlite3_errmsg(db))
            throw UsageProviderError.decodingFailed("SQLite query failed: \(message)")
        }
        defer { sqlite3_finalize(stmt) }
        for (index, value) in bindings.enumerated() {
            sqlite3_bind_int64(stmt, Int32(index + 1), value)
        }
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW { row(stmt); continue }
            if rc == SQLITE_DONE { return }
            let message = String(cString: sqlite3_errmsg(db))
            throw UsageProviderError.decodingFailed("SQLite read failed: \(message)")
        }
    }

    static func blob(_ stmt: OpaquePointer, _ column: Int32) -> [UInt8]? {
        // Fetch the pointer before the size, as SQLite's documentation advises.
        guard let pointer = sqlite3_column_blob(stmt, column) else { return nil }
        let count = Int(sqlite3_column_bytes(stmt, column))
        guard count > 0 else { return nil }
        return [UInt8](UnsafeRawBufferPointer(start: pointer, count: count))
    }

    static func text(_ stmt: OpaquePointer, _ column: Int32) -> String? {
        guard let pointer = sqlite3_column_text(stmt, column) else { return nil }
        return String(cString: pointer)
    }

    /// nil for SQL NULL, so a missing value is never read as 0.
    static func int(_ stmt: OpaquePointer, _ column: Int32) -> Int64? {
        guard sqlite3_column_type(stmt, column) != SQLITE_NULL else { return nil }
        return sqlite3_column_int64(stmt, column)
    }
}
