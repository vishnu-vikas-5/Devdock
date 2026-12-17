import Foundation
import SQLite3

// MARK: - Errors and schema types

public enum SQLiteError: Error, LocalizedError, Equatable, Sendable {
    case notSQLite(String)
    case open(String)
    case sql(String)
    /// Another connection holds a lock for longer than the busy timeout.
    case busy
    /// The file or connection is read-only.
    case readOnly
    /// A write didn't touch exactly the rows it was meant to (the row was
    /// changed or deleted by someone else since it was read).
    case rowChanged
    case notEditable(String)
    case notReadOnlyStatement
    case multipleStatements

    public var errorDescription: String? {
        switch self {
        case .notSQLite(let name):
            return "\(name) isn't a SQLite database."
        case .open(let message):
            return "Couldn't open the database: \(message)"
        case .sql(let message):
            return message
        case .busy:
            return "The database is busy. Another process (often your dev server) is writing to it. Try again in a moment, or stop that process."
        case .readOnly:
            return "The database is read-only. Turn on editing first, or check the file's permissions."
        case .rowChanged:
            return "That row changed or was deleted since it was loaded, so nothing was written. Reload and try again."
        case .notEditable(let reason):
            return reason
        case .notReadOnlyStatement:
            return "The SQL box only runs statements that read (SELECT, EXPLAIN, read-only PRAGMAs). Edit data in the grid, which backs up the file first."
        case .multipleStatements:
            return "Run one statement at a time."
        }
    }
}

public struct DatabaseTable: Hashable, Sendable, Identifiable {
    public enum Kind: String, Sendable { case table, view }
    public let name: String
    public let kind: Kind
    public var id: String { name }

    public init(name: String, kind: Kind) {
        self.name = name
        self.kind = kind
    }
}

public struct DatabaseColumn: Hashable, Sendable, Identifiable {
    public let name: String
    /// The declared type, e.g. "INTEGER" or "varchar(255)". May be empty.
    public let declaredType: String
    public let notNull: Bool
    /// The DEFAULT clause as SQL text (schema, not data).
    public let defaultSQL: String?
    /// 1-based position in the primary key, 0 when not part of it.
    public let primaryKeyIndex: Int
    /// Generated columns can be read but not written.
    public let isGenerated: Bool
    public var id: String { name }

    public init(name: String, declaredType: String, notNull: Bool, defaultSQL: String?,
                primaryKeyIndex: Int, isGenerated: Bool) {
        self.name = name
        self.declaredType = declaredType
        self.notNull = notNull
        self.defaultSQL = defaultSQL
        self.primaryKeyIndex = primaryKeyIndex
        self.isGenerated = isGenerated
    }
}

/// How a row is found again for an update or delete.
public enum RowKey: Hashable, Sendable {
    case rowid(Int64)
    /// Primary key values, in primary key order (WITHOUT ROWID tables).
    case primaryKey([SQLiteValue])
}

public struct TableInfo: Hashable, Sendable {
    public let table: DatabaseTable
    public let columns: [DatabaseColumn]
    /// The name to select the rowid by (`rowid`, `_rowid_` or `oid`, whichever
    /// isn't shadowed by a real column), or nil for views and WITHOUT ROWID tables.
    public let rowIDAlias: String?

    public var primaryKeyColumns: [DatabaseColumn] {
        columns.filter { $0.primaryKeyIndex > 0 }.sorted { $0.primaryKeyIndex < $1.primaryKeyIndex }
    }

    /// Rows can be edited when they can be found again: by rowid, or by a
    /// primary key. Views and keyless WITHOUT ROWID tables are read-only.
    public var isEditable: Bool {
        table.kind == .table && (rowIDAlias != nil || !primaryKeyColumns.isEmpty)
    }

    /// Why `isEditable` is false, in words for the UI.
    public var notEditableReason: String? {
        if table.kind == .view { return "\(table.name) is a view, so its rows can't be edited here." }
        if !isEditable { return "\(table.name) has no rowid or primary key, so Devdock can't tell its rows apart safely." }
        return nil
    }
}

public struct DatabaseRow: Identifiable, Sendable {
    /// Position in the result, used by SwiftUI only.
    public let id: Int
    /// Nil when the row can't be addressed (views, keyless tables).
    public let key: RowKey?
    /// One value per column of `TableInfo.columns`, in the same order.
    public let values: [SQLiteValue]
}

public struct ColumnSort: Hashable, Sendable {
    public var column: String
    public var ascending: Bool
    public init(column: String, ascending: Bool) {
        self.column = column
        self.ascending = ascending
    }
}

public struct TablePage: Sendable {
    public let info: TableInfo
    public let rows: [DatabaseRow]
    public let offset: Int
    /// Rows matching the filter (all rows when there is no filter).
    public let totalRows: Int
}

public struct QueryResult: Sendable {
    public let columns: [String]
    public let rows: [[SQLiteValue]]
    /// True when more rows were available than `rowLimit`.
    public let truncated: Bool
}

// MARK: - Connection

/// A connection to one SQLite file, using the SQLite library that ships
/// with macOS.
///
/// Safety rules this type enforces:
/// - It never creates a file (`SQLITE_OPEN_CREATE` is not passed).
/// - A read-only connection also sets `PRAGMA query_only`, so nothing can
///   write through it even by mistake.
/// - `trusted_schema` is off, so a database's schema can't call
///   application-defined functions with side effects.
/// - Every write runs in its own `BEGIN IMMEDIATE` transaction and is
///   rolled back unless it changed exactly the rows it targeted.
/// - Nothing here logs; values only leave through the return types.
///
/// All calls are serialized by a lock, so one connection can be used from
/// background tasks.
public final class SQLiteDatabase: @unchecked Sendable {
    public let url: URL
    public let isReadOnly: Bool
    public static let busyTimeoutMilliseconds: Int32 = 2_000

    private var handle: OpaquePointer?
    private let lock = NSLock()

    public init(url: URL, readOnly: Bool) throws {
        guard DatabaseScanner.hasSQLiteHeader(url) else {
            throw SQLiteError.notSQLite(url.lastPathComponent)
        }
        var db = try Self.open(url, readOnly: readOnly)
        // A WAL database whose -shm file doesn't exist yet (nobody else has
        // it open) can't be read by a read-only connection, because SQLite
        // has to create that file first. Fall back to a read-write handle;
        // `query_only` below still refuses every write.
        if readOnly, Self.probe(db) == SQLITE_CANTOPEN {
            sqlite3_close_v2(db)
            db = try Self.open(url, readOnly: false)
        }
        self.url = url
        self.isReadOnly = readOnly
        self.handle = db
        sqlite3_busy_timeout(db, Self.busyTimeoutMilliseconds)
        sqlite3_extended_result_codes(db, 1)
        // Best effort: older SQLite builds may not know trusted_schema.
        _ = sqlite3_exec(db, "PRAGMA trusted_schema = OFF", nil, nil, nil)
        if readOnly {
            _ = sqlite3_exec(db, "PRAGMA query_only = ON", nil, nil, nil)
        }
    }

    private static func open(_ url: URL, readOnly: Bool) throws -> OpaquePointer {
        var db: OpaquePointer?
        let flags = (readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE) | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(url.path, &db, flags, nil)
        guard rc == SQLITE_OK, let db else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "error \(rc)"
            sqlite3_close_v2(db)
            throw SQLiteError.open(message)
        }
        return db
    }

    /// Reads the schema once and returns the primary result code.
    private static func probe(_ db: OpaquePointer) -> Int32 {
        sqlite3_exec(db, "SELECT count(*) FROM sqlite_master", nil, nil, nil) & 0xFF
    }

    deinit {
        close()
    }

    public func close() {
        lock.locked {
            if let handle { sqlite3_close_v2(handle) }
            handle = nil
        }
    }

    // MARK: Schema

    public func tables() throws -> [DatabaseTable] {
        try lock.locked {
            let db = try connection()
            let stmt = try Statement(db, """
                SELECT name, type FROM sqlite_master
                WHERE type IN ('table', 'view') AND name NOT LIKE 'sqlite\\_%' ESCAPE '\\'
                ORDER BY name COLLATE NOCASE
                """)
            var result: [DatabaseTable] = []
            while try stmt.step() {
                guard case .text(let name) = stmt.value(at: 0),
                      case .text(let type) = stmt.value(at: 1) else { continue }
                result.append(DatabaseTable(name: name, kind: type == "view" ? .view : .table))
            }
            return result
        }
    }

    public func info(for table: DatabaseTable) throws -> TableInfo {
        try lock.locked { try tableInfo(table) }
    }

    // MARK: Reading

    /// One page of a table or view.
    /// - Parameters:
    ///   - filter: rows where any column's text contains this (case-insensitive for ASCII).
    ///   - sort: column to order by; without it, rows come in rowid / primary key order.
    public func page(of table: DatabaseTable, offset: Int, limit: Int,
                     filter: String? = nil, sort: ColumnSort? = nil) throws -> TablePage {
        try lock.locked {
            let db = try connection()
            let info = try tableInfo(table)
            let quotedTable = Self.quote(table.name)
            let columnList = info.columns.map { Self.quote($0.name) }

            var whereSQL = ""
            var whereArgs: [SQLiteValue] = []
            if let filter, !filter.trimmingCharacters(in: .whitespaces).isEmpty, !info.columns.isEmpty {
                let pattern = "%" + Self.escapeLike(filter) + "%"
                whereSQL = " WHERE " + columnList
                    .map { "CAST(\($0) AS TEXT) LIKE ? ESCAPE '\\'" }
                    .joined(separator: " OR ")
                whereArgs = Array(repeating: .text(pattern), count: columnList.count)
            }

            var orderSQL = ""
            if let sort, info.columns.contains(where: { $0.name == sort.column }) {
                orderSQL = " ORDER BY \(Self.quote(sort.column)) \(sort.ascending ? "ASC" : "DESC")"
                if let alias = info.rowIDAlias { orderSQL += ", \(alias)" }
            } else if let alias = info.rowIDAlias {
                orderSQL = " ORDER BY \(alias)"
            } else if !info.primaryKeyColumns.isEmpty {
                orderSQL = " ORDER BY " + info.primaryKeyColumns.map { Self.quote($0.name) }.joined(separator: ", ")
            }

            // Count matching rows.
            let countStmt = try Statement(db, "SELECT count(*) FROM \(quotedTable)\(whereSQL)")
            try countStmt.bind(whereArgs)
            var total = 0
            if try countStmt.step(), case .integer(let n) = countStmt.value(at: 0) { total = Int(n) }

            // Fetch the page. The rowid, when there is one, comes first.
            let selectList = (info.rowIDAlias.map { [$0] } ?? []) + columnList
            let sql = "SELECT \(selectList.isEmpty ? "*" : selectList.joined(separator: ", ")) FROM \(quotedTable)"
                + whereSQL + orderSQL + " LIMIT ? OFFSET ?"
            let stmt = try Statement(db, sql)
            try stmt.bind(whereArgs + [.integer(Int64(max(limit, 0))), .integer(Int64(max(offset, 0)))])

            let pkPositions = info.primaryKeyColumns.compactMap { pk in info.columns.firstIndex(of: pk) }
            let hasRowID = info.rowIDAlias != nil
            var rows: [DatabaseRow] = []
            while try stmt.step() {
                let start: Int32 = hasRowID ? 1 : 0
                var values: [SQLiteValue] = []
                values.reserveCapacity(info.columns.count)
                for i in start..<stmt.columnCount { values.append(stmt.value(at: i)) }

                var key: RowKey?
                if info.table.kind == .table {
                    if hasRowID, case .integer(let rowid) = stmt.value(at: 0) {
                        key = .rowid(rowid)
                    } else if !pkPositions.isEmpty, pkPositions.allSatisfy({ $0 < values.count }) {
                        key = .primaryKey(pkPositions.map { values[$0] })
                    }
                }
                rows.append(DatabaseRow(id: offset + rows.count, key: key, values: values))
            }
            return TablePage(info: info, rows: rows, offset: offset, totalRows: total)
        }
    }

    /// Runs one read-only statement, such as a SELECT, and returns up to
    /// `rowLimit` rows. Statements that would write are refused before they run.
    public func query(_ sql: String, rowLimit: Int = 1_000) throws -> QueryResult {
        try lock.locked {
            let db = try connection()
            var raw: OpaquePointer?
            var hasMoreStatements = false
            let rc = sql.withCString { cSQL -> Int32 in
                var tail: UnsafePointer<CChar>?
                let rc = sqlite3_prepare_v2(db, cSQL, -1, &raw, &tail)
                // Whatever follows the first statement must compile to
                // nothing (blank, comments, semicolons). `tail` points into
                // cSQL, so it's only read inside this closure.
                if rc == SQLITE_OK, let tail, tail.pointee != 0 {
                    var next: OpaquePointer?
                    let nextRC = sqlite3_prepare_v2(db, tail, -1, &next, nil)
                    hasMoreStatements = nextRC != SQLITE_OK || next != nil
                    sqlite3_finalize(next)
                }
                return rc
            }
            guard rc == SQLITE_OK else { throw Self.error(db, rc) }
            guard let raw else { return QueryResult(columns: [], rows: [], truncated: false) } // only blanks or comments
            let stmt = Statement(adopting: raw, db: db)
            if hasMoreStatements { throw SQLiteError.multipleStatements }
            guard sqlite3_stmt_readonly(raw) != 0 else { throw SQLiteError.notReadOnlyStatement }

            let columns = (0..<stmt.columnCount).map { i -> String in
                sqlite3_column_name(raw, i).map { String(cString: $0) } ?? "column \(i + 1)"
            }
            var rows: [[SQLiteValue]] = []
            var truncated = false
            while try stmt.step() {
                if rows.count >= rowLimit { truncated = true; break }
                rows.append((0..<stmt.columnCount).map { stmt.value(at: $0) })
            }
            return QueryResult(columns: columns, rows: rows, truncated: truncated)
        }
    }

    // MARK: Writing

    /// Sets one column of one row. Text bound to an INTEGER, REAL or NUMERIC
    /// column is converted by SQLite's type affinity, as if typed in SQL.
    public func update(_ info: TableInfo, key: RowKey, column: String, to value: SQLiteValue) throws {
        guard info.isEditable else { throw SQLiteError.notEditable(info.notEditableReason ?? "Not editable.") }
        guard let target = info.columns.first(where: { $0.name == column }) else {
            throw SQLiteError.notEditable("\(column) isn't a column of \(info.table.name).")
        }
        guard !target.isGenerated else {
            throw SQLiteError.notEditable("\(column) is a generated column, so SQLite computes it.")
        }
        let (whereSQL, keyArgs) = try Self.keyClause(info, key)
        let sql = "UPDATE \(Self.quote(info.table.name)) SET \(Self.quote(column)) = ? WHERE \(whereSQL)"
        try write(expectedChanges: 1) { db in
            let stmt = try Statement(db, sql)
            try stmt.bind([value] + keyArgs)
            _ = try stmt.step()
        }
    }

    /// Inserts a row. Columns left out of `values` get their default (or NULL).
    /// - Returns: the new row's rowid (0 for WITHOUT ROWID tables).
    @discardableResult
    public func insert(_ info: TableInfo, values: [String: SQLiteValue]) throws -> Int64 {
        guard info.table.kind == .table else {
            throw SQLiteError.notEditable(info.notEditableReason ?? "Not editable.")
        }
        let columns = info.columns.filter { !$0.isGenerated && values[$0.name] != nil }
        let table = Self.quote(info.table.name)
        let sql: String
        if columns.isEmpty {
            sql = "INSERT INTO \(table) DEFAULT VALUES"
        } else {
            let names = columns.map { Self.quote($0.name) }.joined(separator: ", ")
            let marks = Array(repeating: "?", count: columns.count).joined(separator: ", ")
            sql = "INSERT INTO \(table) (\(names)) VALUES (\(marks))"
        }
        var rowid: Int64 = 0
        try write(expectedChanges: 1) { db in
            let stmt = try Statement(db, sql)
            try stmt.bind(columns.compactMap { values[$0.name] })
            _ = try stmt.step()
            rowid = sqlite3_last_insert_rowid(db)
        }
        return rowid
    }

    /// Deletes rows, all or none: if any row is already gone, nothing is deleted.
    public func delete(_ info: TableInfo, keys: [RowKey]) throws {
        guard info.isEditable else { throw SQLiteError.notEditable(info.notEditableReason ?? "Not editable.") }
        guard !keys.isEmpty else { return }
        let table = Self.quote(info.table.name)
        let clauses = try keys.map { try Self.keyClause(info, $0) }
        try write(expectedChanges: keys.count) { db in
            for (whereSQL, args) in clauses {
                let stmt = try Statement(db, "DELETE FROM \(table) WHERE \(whereSQL)")
                try stmt.bind(args)
                _ = try stmt.step()
            }
        }
    }

    // MARK: Backup

    /// Copies the whole database, including changes still in its WAL file,
    /// to `destination` with SQLite's online backup API. The copy is created
    /// with owner-only permissions (0600).
    public func backup(to destination: URL) throws {
        try lock.locked {
            let source = try connection()
            let fm = FileManager.default
            guard !fm.fileExists(atPath: destination.path) else {
                throw SQLiteError.open("A backup already exists at \(destination.lastPathComponent).")
            }
            guard fm.createFile(atPath: destination.path, contents: nil,
                                attributes: [.posixPermissions: 0o600]) else {
                throw SQLiteError.open("Couldn't create \(destination.lastPathComponent).")
            }
            var dest: OpaquePointer?
            let openRC = sqlite3_open_v2(destination.path, &dest, SQLITE_OPEN_READWRITE, nil)
            defer { sqlite3_close_v2(dest) }
            guard openRC == SQLITE_OK, let dest else {
                try? fm.removeItem(at: destination)
                throw SQLiteError.open("Couldn't open the backup file.")
            }
            guard let backup = sqlite3_backup_init(dest, "main", source, "main") else {
                let error = Self.error(dest, sqlite3_errcode(dest))
                try? fm.removeItem(at: destination)
                throw error
            }
            var rc: Int32 = SQLITE_OK
            var attempts = 0
            repeat {
                rc = sqlite3_backup_step(backup, -1)
                if rc == SQLITE_BUSY || rc == SQLITE_LOCKED {
                    attempts += 1
                    Thread.sleep(forTimeInterval: 0.1)
                }
            } while (rc == SQLITE_OK || rc == SQLITE_BUSY || rc == SQLITE_LOCKED) && attempts < 50
            sqlite3_backup_finish(backup)
            guard rc == SQLITE_DONE else {
                try? fm.removeItem(at: destination)
                throw (rc & 0xFF) == SQLITE_BUSY || (rc & 0xFF) == SQLITE_LOCKED ? SQLiteError.busy : Self.error(dest, rc)
            }
            // The copy inherits WAL mode from the source. Switch it to a plain
            // rollback journal so the backup stays one self-contained file
            // that opens read-only.
            _ = sqlite3_exec(dest, "PRAGMA journal_mode=DELETE", nil, nil, nil)
        }
    }

    // MARK: Helpers

    /// Quotes an identifier for SQL: wraps it in double quotes and doubles
    /// any double quote inside.
    public static func quote(_ identifier: String) -> String {
        "\"" + identifier.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// Escapes `\`, `%` and `_` for a LIKE pattern used with `ESCAPE '\'`.
    public static func escapeLike(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    private func connection() throws -> OpaquePointer {
        guard let handle else { throw SQLiteError.open("The database is closed.") }
        return handle
    }

    /// Must be called with the lock held.
    private func tableInfo(_ table: DatabaseTable) throws -> TableInfo {
        let db = try connection()
        // table_xinfo also lists generated columns (hidden = 2 or 3);
        // hidden = 1 marks virtual table internals, which SELECT * skips too.
        let stmt = try Statement(db, """
            SELECT name, type, "notnull", dflt_value, pk, hidden
            FROM pragma_table_xinfo(?) WHERE hidden IN (0, 2, 3) ORDER BY cid
            """)
        try stmt.bind([.text(table.name)])
        var columns: [DatabaseColumn] = []
        while try stmt.step() {
            guard case .text(let name) = stmt.value(at: 0) else { continue }
            let type: String
            if case .text(let t) = stmt.value(at: 1) { type = t } else { type = "" }
            let notNull: Bool
            if case .integer(let n) = stmt.value(at: 2) { notNull = n != 0 } else { notNull = false }
            let defaultSQL: String?
            if case .text(let d) = stmt.value(at: 3) { defaultSQL = d } else { defaultSQL = nil }
            let pk: Int
            if case .integer(let p) = stmt.value(at: 4) { pk = Int(p) } else { pk = 0 }
            let hidden: Int64
            if case .integer(let h) = stmt.value(at: 5) { hidden = h } else { hidden = 0 }
            columns.append(DatabaseColumn(name: name, declaredType: type, notNull: notNull,
                                          defaultSQL: defaultSQL, primaryKeyIndex: pk,
                                          isGenerated: hidden == 2 || hidden == 3))
        }

        // Views and WITHOUT ROWID tables have no rowid: selecting it fails to prepare.
        var alias: String?
        if table.kind == .table {
            let taken = Set(columns.map { $0.name.lowercased() })
            for candidate in ["rowid", "_rowid_", "oid"] where !taken.contains(candidate) {
                if (try? Statement(db, "SELECT \(candidate) FROM \(Self.quote(table.name)) LIMIT 0")) != nil {
                    alias = candidate
                }
                break
            }
        }
        return TableInfo(table: table, columns: columns, rowIDAlias: alias)
    }

    private static func keyClause(_ info: TableInfo, _ key: RowKey) throws -> (String, [SQLiteValue]) {
        switch key {
        case .rowid(let rowid):
            guard let alias = info.rowIDAlias else {
                throw SQLiteError.notEditable(info.notEditableReason ?? "Rows can't be addressed.")
            }
            return ("\(alias) = ?", [.integer(rowid)])
        case .primaryKey(let values):
            let pk = info.primaryKeyColumns
            guard !pk.isEmpty, pk.count == values.count else {
                throw SQLiteError.notEditable(info.notEditableReason ?? "Rows can't be addressed.")
            }
            // IS rather than = so a NULL key part still matches.
            return (pk.map { "\(quote($0.name)) IS ?" }.joined(separator: " AND "), values)
        }
    }

    /// Runs `body` in a `BEGIN IMMEDIATE` transaction and commits only when
    /// it changed exactly `expectedChanges` rows. Takes the lock itself.
    private func write(expectedChanges: Int, _ body: (OpaquePointer) throws -> Void) throws {
        try lock.locked {
            let db = try connection()
            guard !isReadOnly else { throw SQLiteError.readOnly }
            try exec(db, "BEGIN IMMEDIATE")
            let before = sqlite3_total_changes(db)
            do {
                try body(db)
                let changed = Int(sqlite3_total_changes(db) - before)
                guard changed == expectedChanges else { throw SQLiteError.rowChanged }
                try exec(db, "COMMIT")
            } catch {
                _ = sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
                throw error
            }
        }
    }

    private func exec(_ db: OpaquePointer, _ sql: String) throws {
        let rc = sqlite3_exec(db, sql, nil, nil, nil)
        guard rc == SQLITE_OK else { throw Self.error(db, rc) }
    }

    fileprivate static func error(_ db: OpaquePointer?, _ rc: Int32) -> SQLiteError {
        switch rc & 0xFF {
        case SQLITE_BUSY, SQLITE_LOCKED: return .busy
        case SQLITE_READONLY: return .readOnly
        default:
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "SQLite error \(rc)"
            return .sql(message)
        }
    }
}

// MARK: - Prepared statement

/// `SQLITE_TRANSIENT` is a C macro Swift can't import: it tells SQLite to
/// copy bound text and blobs before the call returns.
private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private final class Statement {
    let pointer: OpaquePointer
    private let db: OpaquePointer

    init(_ db: OpaquePointer, _ sql: String) throws {
        var raw: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &raw, nil)
        guard rc == SQLITE_OK, let raw else {
            sqlite3_finalize(raw)
            throw SQLiteDatabase.error(db, rc)
        }
        self.pointer = raw
        self.db = db
    }

    init(adopting pointer: OpaquePointer, db: OpaquePointer) {
        self.pointer = pointer
        self.db = db
    }

    deinit {
        sqlite3_finalize(pointer)
    }

    var columnCount: Int32 { sqlite3_column_count(pointer) }

    func bind(_ values: [SQLiteValue]) throws {
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let rc: Int32
            switch value {
            case .null:
                rc = sqlite3_bind_null(pointer, index)
            case .integer(let v):
                rc = sqlite3_bind_int64(pointer, index, v)
            case .real(let v):
                rc = sqlite3_bind_double(pointer, index, v)
            case .text(let v):
                rc = sqlite3_bind_text(pointer, index, v, -1, SQLITE_TRANSIENT)
            case .blob(let data):
                if data.isEmpty {
                    rc = sqlite3_bind_zeroblob(pointer, index, 0)
                } else {
                    rc = data.withUnsafeBytes {
                        sqlite3_bind_blob(pointer, index, $0.baseAddress, Int32($0.count), SQLITE_TRANSIENT)
                    }
                }
            }
            guard rc == SQLITE_OK else { throw SQLiteDatabase.error(db, rc) }
        }
    }

    /// - Returns: true when a row is ready to read, false when done.
    func step() throws -> Bool {
        let rc = sqlite3_step(pointer)
        switch rc {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: throw SQLiteDatabase.error(db, rc)
        }
    }

    func value(at index: Int32) -> SQLiteValue {
        switch sqlite3_column_type(pointer, index) {
        case SQLITE_INTEGER:
            return .integer(sqlite3_column_int64(pointer, index))
        case SQLITE_FLOAT:
            return .real(sqlite3_column_double(pointer, index))
        case SQLITE_TEXT:
            guard let text = sqlite3_column_text(pointer, index) else { return .text("") }
            let count = Int(sqlite3_column_bytes(pointer, index))
            return .text(String(decoding: UnsafeBufferPointer(start: text, count: count), as: UTF8.self))
        case SQLITE_BLOB:
            let count = Int(sqlite3_column_bytes(pointer, index))
            guard count > 0, let bytes = sqlite3_column_blob(pointer, index) else { return .blob(Data()) }
            return .blob(Data(bytes: bytes, count: count))
        default:
            return .null
        }
    }
}
