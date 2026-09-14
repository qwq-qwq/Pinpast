import Foundation
import SQLite3

enum SQLiteError: LocalizedError {
    case open(path: String, message: String, noPermission: Bool)
    case query(String)
    case backup(String)

    var errorDescription: String? {
        switch self {
        case let .open(path, message, noPermission):
            noPermission ? "No access to \(path). Pinpast needs Full Disk Access." : "Could not open \(path): \(message)"
        case let .query(message): "Database query failed: \(message)"
        case let .backup(message): "Could not copy the database: \(message)"
        }
    }

    var isNoPermission: Bool {
        if case let .open(_, _, noPermission) = self { return noPermission }
        return false
    }
}

/// Тонкая обёртка над SQLite3: чтение базы Photos и её копирование снимком.
final class SQLiteDatabase {
    private let handle: OpaquePointer

    init(path: String, readOnly: Bool = true) throws {
        var db: OpaquePointer?
        let flags = readOnly ? SQLITE_OPEN_READONLY : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        let rc = sqlite3_open_v2(path, &db, flags, nil)
        guard rc == SQLITE_OK, let db else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "code \(rc)"
            let noPermission = db.map { sqlite3_system_errno($0) } == EPERM
            sqlite3_close(db)
            throw SQLiteError.open(path: path, message: message, noPermission: noPermission)
        }
        handle = db
        sqlite3_busy_timeout(handle, 3000)
    }

    deinit { sqlite3_close(handle) }

    var lastError: String { String(cString: sqlite3_errmsg(handle)) }

    func query(_ sql: String, row: (SQLiteRow) throws -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw SQLiteError.query(lastError)
        }
        defer { sqlite3_finalize(statement) }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try row(SQLiteRow(statement: statement))
            case SQLITE_DONE: return
            default: throw SQLiteError.query(lastError)
            }
        }
    }

    func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw SQLiteError.query(lastError) }
    }

    /// Переводит копию в журнал DELETE: база Photos в режиме WAL, и без файлов -wal и -shm
    /// соединение только на чтение её не откроет. Заодно вливает журнал -wal, если он скопирован рядом.
    static func makeStandalone(_ path: String) throws {
        try SQLiteDatabase(path: path, readOnly: false).execute("PRAGMA journal_mode = DELETE")
    }

    func columns(of table: String) throws -> Set<String> {
        var names = Set<String>()
        try query("PRAGMA table_info(\(table))") { names.insert($0.text(1) ?? "") }
        return names
    }

    /// Консистентный снимок живой базы одним шагом backup: читатель в WAL не мешает Photos писать.
    static func backup(from source: String, to destination: String) throws {
        let from = try SQLiteDatabase(path: source)
        let to = try SQLiteDatabase(path: destination, readOnly: false)
        guard let backup = sqlite3_backup_init(to.handle, "main", from.handle, "main") else {
            throw SQLiteError.backup(to.lastError)
        }
        let rc = sqlite3_backup_step(backup, -1)
        sqlite3_backup_finish(backup)
        guard rc == SQLITE_DONE else {
            throw SQLiteError.backup(rc == SQLITE_BUSY || rc == SQLITE_LOCKED ? "the database is busy in Photos" : from.lastError)
        }
        try to.execute("PRAGMA journal_mode = DELETE")
    }
}

struct SQLiteRow {
    fileprivate let statement: OpaquePointer

    func isNull(_ index: Int32) -> Bool { sqlite3_column_type(statement, index) == SQLITE_NULL }
    func int(_ index: Int32) -> Int64 { sqlite3_column_int64(statement, index) }
    func double(_ index: Int32) -> Double { sqlite3_column_double(statement, index) }

    func text(_ index: Int32) -> String? {
        guard let pointer = sqlite3_column_text(statement, index) else { return nil }
        return String(cString: pointer)
    }

    func blob(_ index: Int32) -> Data? {
        guard let pointer = sqlite3_column_blob(statement, index) else { return nil }
        return Data(bytes: pointer, count: Int(sqlite3_column_bytes(statement, index)))
    }
}
