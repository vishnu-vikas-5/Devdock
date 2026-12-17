import XCTest
import SQLite3
@testable import DevdockCore

/// Tests use made-up rows only. Assertions compare values but failure
/// messages print `SQLiteValue`'s redacted description, never the data.
final class DatabaseTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("devdock-db-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Creates a database with raw SQLite so the code under test doesn't
    /// build its own fixtures.
    private func makeDatabase(_ name: String, _ sql: String, in dir: URL? = nil) throws -> URL {
        let url = (dir ?? folder).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        return url
    }

    private let schema = """
        CREATE TABLE users(id INTEGER PRIMARY KEY, email TEXT NOT NULL DEFAULT 'none', age INTEGER,
                           label TEXT GENERATED ALWAYS AS (email || '!') VIRTUAL);
        CREATE TABLE kv(k TEXT PRIMARY KEY, v) WITHOUT ROWID;
        CREATE TABLE shadow("rowid" TEXT, n INT);
        CREATE VIEW adults AS SELECT email FROM users WHERE age >= 18;
        INSERT INTO users(email, age) VALUES ('a_b@example.test', 30), ('100%', 12), ('c@example.test', 50);
        INSERT INTO kv VALUES ('one', 1), ('two', 2);
        INSERT INTO shadow VALUES ('x', 1);
        """

    // MARK: Scanner

    func testScannerFindsSQLiteFilesAndSkipsTheRest() throws {
        let project = folder.appendingPathComponent("project", isDirectory: true)
        _ = try makeDatabase("dev.db", schema, in: project)
        _ = try makeDatabase("data/app.sqlite3", "CREATE TABLE t(x);", in: project)
        _ = try makeDatabase("node_modules/pkg/test.db", "CREATE TABLE t(x);", in: project)
        _ = try makeDatabase(".git/objects.db", "CREATE TABLE t(x);", in: project)
        // A .db file that isn't SQLite.
        try Data("not a database".utf8).write(to: project.appendingPathComponent("fake.db"))
        // A SQLite file with an extension Devdock doesn't look at.
        _ = try makeDatabase("notes.txt", "CREATE TABLE t(x);", in: project)

        let result = DatabaseScanner().scan(roots: [project.path, project.path])
        let names = result.folders.flatMap { $0.files.map(\.name) }.sorted()
        XCTAssertEqual(names, ["app.sqlite3", "dev.db"])
        XCTAssertEqual(result.folders.count, 2)
        XCTAssertTrue(result.truncatedRoots.isEmpty)
    }

    func testScannerRespectsDepthAndEntryLimits() throws {
        let deep = folder.appendingPathComponent("a/b/c/d", isDirectory: true)
        _ = try makeDatabase("deep.db", "CREATE TABLE t(x);", in: deep)
        XCTAssertEqual(DatabaseScanner(maxDepth: 2).scan(roots: [folder.path]).fileCount, 0)
        XCTAssertEqual(DatabaseScanner(maxDepth: 8).scan(roots: [folder.path]).fileCount, 1)
        XCTAssertEqual(DatabaseScanner(maxEntriesPerRoot: 2).scan(roots: [folder.path]).truncatedRoots.count, 1)
    }

    func testSearchRootsKeepsProjectsInsideHomeOnly() {
        let roots = DatabaseScanner.searchRoots(
            userFolders: ["/data/dbs", "/"],
            projectFolders: ["/", "/Users/me", "/Users/me/code/api", "/opt/tool", "/Users/me/code/api/"],
            home: "/Users/me")
        XCTAssertEqual(roots, ["/data/dbs", "/Users/me/code/api"])
    }

    // MARK: Reading

    func testListsTablesAndColumns() throws {
        let db = try SQLiteDatabase(url: try makeDatabase("t.db", schema), readOnly: true)
        let tables = try db.tables()
        XCTAssertEqual(tables.map(\.name), ["adults", "kv", "shadow", "users"])
        XCTAssertEqual(tables.first?.kind, .view)

        let users = try db.info(for: DatabaseTable(name: "users", kind: .table))
        XCTAssertEqual(users.columns.map(\.name), ["id", "email", "age", "label"])
        XCTAssertEqual(users.rowIDAlias, "rowid")
        XCTAssertTrue(users.columns[3].isGenerated)
        XCTAssertTrue(users.isEditable)

        let kv = try db.info(for: DatabaseTable(name: "kv", kind: .table))
        XCTAssertNil(kv.rowIDAlias)
        XCTAssertEqual(kv.primaryKeyColumns.map(\.name), ["k"])
        XCTAssertTrue(kv.isEditable)

        let shadow = try db.info(for: DatabaseTable(name: "shadow", kind: .table))
        XCTAssertEqual(shadow.rowIDAlias, "_rowid_")

        let view = try db.info(for: DatabaseTable(name: "adults", kind: .view))
        XCTAssertFalse(view.isEditable)
        XCTAssertNotNil(view.notEditableReason)
    }

    func testPagingFilterAndSort() throws {
        let db = try SQLiteDatabase(url: try makeDatabase("t.db", schema), readOnly: true)
        let users = DatabaseTable(name: "users", kind: .table)

        let first = try db.page(of: users, offset: 0, limit: 2)
        XCTAssertEqual(first.totalRows, 3)
        XCTAssertEqual(first.rows.count, 2)
        XCTAssertEqual(first.rows[0].key, .rowid(1))
        XCTAssertEqual(first.rows[0].values.count, 4)

        let second = try db.page(of: users, offset: 2, limit: 2)
        XCTAssertEqual(second.rows.map(\.key), [.rowid(3)])

        // `_` and `%` are matched literally.
        XCTAssertEqual(try db.page(of: users, offset: 0, limit: 10, filter: "_").totalRows, 1)
        XCTAssertEqual(try db.page(of: users, offset: 0, limit: 10, filter: "%").totalRows, 1)

        let sorted = try db.page(of: users, offset: 0, limit: 10, sort: ColumnSort(column: "age", ascending: false))
        XCTAssertEqual(sorted.rows.map(\.key), [.rowid(3), .rowid(1), .rowid(2)])

        let kv = try db.page(of: DatabaseTable(name: "kv", kind: .table), offset: 0, limit: 10)
        XCTAssertEqual(kv.rows.first?.key, .primaryKey([.text("one")]))

        let view = try db.page(of: DatabaseTable(name: "adults", kind: .view), offset: 0, limit: 10)
        XCTAssertEqual(view.totalRows, 2)
        XCTAssertNil(view.rows.first?.key)
    }

    func testQueryRunsReadOnlyStatementsOnly() throws {
        let db = try SQLiteDatabase(url: try makeDatabase("t.db", schema), readOnly: false)
        let result = try db.query("SELECT count(*) AS n FROM users; -- trailing comment")
        XCTAssertEqual(result.columns, ["n"])
        XCTAssertEqual(result.rows.first?.first, .integer(3))

        XCTAssertThrowsError(try db.query("DELETE FROM users")) {
            XCTAssertEqual($0 as? SQLiteError, .notReadOnlyStatement)
        }
        XCTAssertThrowsError(try db.query("SELECT 1; DELETE FROM users")) {
            XCTAssertEqual($0 as? SQLiteError, .multipleStatements)
        }
        XCTAssertEqual(try db.query("SELECT count(*) FROM users").rows.first?.first, .integer(3))
        XCTAssertTrue(try db.query("SELECT * FROM users", rowLimit: 2).truncated)
    }

    // MARK: Writing

    func testReadOnlyConnectionRefusesWrites() throws {
        let db = try SQLiteDatabase(url: try makeDatabase("t.db", schema), readOnly: true)
        let info = try db.info(for: DatabaseTable(name: "users", kind: .table))
        XCTAssertThrowsError(try db.update(info, key: .rowid(1), column: "age", to: .text("31"))) {
            XCTAssertEqual($0 as? SQLiteError, .readOnly)
        }
    }

    func testUpdateInsertDelete() throws {
        let url = try makeDatabase("t.db", schema)
        let db = try SQLiteDatabase(url: url, readOnly: false)
        let users = DatabaseTable(name: "users", kind: .table)
        let info = try db.info(for: users)

        // Text typed into an INTEGER column is stored as an integer.
        try db.update(info, key: .rowid(1), column: "age", to: .text("31"))
        XCTAssertEqual(try db.page(of: users, offset: 0, limit: 1).rows[0].values[2], .integer(31))

        try db.update(info, key: .rowid(1), column: "age", to: .null)
        XCTAssertEqual(try db.page(of: users, offset: 0, limit: 1).rows[0].values[2], .null)

        // A row that no longer exists is reported, not silently ignored.
        XCTAssertThrowsError(try db.update(info, key: .rowid(99), column: "age", to: .integer(1))) {
            XCTAssertEqual($0 as? SQLiteError, .rowChanged)
        }
        XCTAssertThrowsError(try db.update(info, key: .rowid(1), column: "label", to: .text("x")))

        let rowid = try db.insert(info, values: ["age": .text("7")])
        XCTAssertEqual(rowid, 4)
        let inserted = try db.page(of: users, offset: 3, limit: 1).rows[0]
        XCTAssertEqual(inserted.values[1], .text("none")) // the column default

        // Deleting is all or nothing.
        XCTAssertThrowsError(try db.delete(info, keys: [.rowid(2), .rowid(99)]))
        XCTAssertEqual(try db.page(of: users, offset: 0, limit: 10).totalRows, 4)
        try db.delete(info, keys: [.rowid(2), .rowid(4)])
        XCTAssertEqual(try db.page(of: users, offset: 0, limit: 10).totalRows, 2)

        // WITHOUT ROWID tables are edited by primary key.
        let kvTable = DatabaseTable(name: "kv", kind: .table)
        let kv = try db.info(for: kvTable)
        try db.update(kv, key: .primaryKey([.text("two")]), column: "v", to: .integer(22))
        XCTAssertEqual(try db.query("SELECT v FROM kv WHERE k = 'two'").rows.first?.first, .integer(22))
    }

    func testIdentifiersAreQuoted() throws {
        let url = try makeDatabase("t.db", #"CREATE TABLE "odd ""name"""("a b" TEXT); INSERT INTO "odd ""name"""("a b") VALUES ('v');"#)
        let db = try SQLiteDatabase(url: url, readOnly: false)
        let table = try XCTUnwrap(db.tables().first)
        XCTAssertEqual(table.name, #"odd "name""#)
        let info = try db.info(for: table)
        try db.update(info, key: .rowid(1), column: "a b", to: .text("w"))
        XCTAssertEqual(try db.page(of: table, offset: 0, limit: 1).rows[0].values, [.text("w")])
    }

    func testRefusesFilesThatAreNotSQLite() throws {
        let url = folder.appendingPathComponent("fake.db")
        try Data("hello".utf8).write(to: url)
        XCTAssertThrowsError(try SQLiteDatabase(url: url, readOnly: true))
        // Opening never creates a missing file.
        XCTAssertThrowsError(try SQLiteDatabase(url: folder.appendingPathComponent("missing.db"), readOnly: false))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("missing.db").path))
    }

    func testOpensClosedWALDatabaseReadOnly() throws {
        // A WAL database that nobody has open, as after a clean shutdown or a
        // fresh checkout: the file stays in WAL mode, with no -wal or -shm.
        // (macOS's SQLite may keep those files after closing, so remove them;
        // the last close has already checkpointed everything.)
        let url = try makeDatabase("closed-wal.db", "PRAGMA journal_mode=WAL; CREATE TABLE t(x); INSERT INTO t VALUES (7);")
        for suffix in ["-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: url.path + suffix)
        }
        let db = try SQLiteDatabase(url: url, readOnly: true)
        XCTAssertEqual(try db.query("SELECT x FROM t").rows.first?.first, .integer(7))
        XCTAssertThrowsError(try db.query("INSERT INTO t VALUES (8)"))
    }

    // MARK: Backups

    func testBackupCopiesWALChangesAndPrunes() throws {
        let url = try makeDatabase("wal.db", "PRAGMA journal_mode=WAL; CREATE TABLE t(x); INSERT INTO t VALUES (1);")
        // Keep a writer open so the change stays in the -wal file.
        var writer: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &writer), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(writer, "PRAGMA wal_autocheckpoint=0; INSERT INTO t VALUES (2);", nil, nil, nil), SQLITE_OK)
        defer { sqlite3_close(writer) }

        let db = try SQLiteDatabase(url: url, readOnly: true)
        let backups = DatabaseBackups(paths: AppPaths(directory: folder.appendingPathComponent("support")), keep: 2)
        var made: [URL] = []
        for i in 0..<3 {
            made.append(try backups.makeBackup(of: db, now: Date(timeIntervalSince1970: TimeInterval(1_000 + i))))
        }
        XCTAssertEqual(backups.backups(for: url), [made[2], made[1]])
        XCTAssertFalse(FileManager.default.fileExists(atPath: made[0].path))

        let attributes = try FileManager.default.attributesOfItem(atPath: made[2].path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        let copy = try SQLiteDatabase(url: made[2], readOnly: true)
        XCTAssertEqual(try copy.query("SELECT count(*) FROM t").rows.first?.first, .integer(2))
    }

    // MARK: Values and lsof parsing

    func testValuesNeverPrintTheirContents() {
        let value = SQLiteValue.text("sample-cell-content")
        XCTAssertFalse(String(describing: value).contains("sample-cell-content"))
        XCTAssertFalse(String(reflecting: value).contains("sample-cell-content"))
        XCTAssertFalse("\(value)".contains("sample-cell-content"))
        var dumped = ""
        dump(value, to: &dumped)
        XCTAssertFalse(dumped.contains("sample-cell-content"))
        XCTAssertTrue(SQLiteValue.blob(Data(repeating: 0, count: 2048)).displayText().hasPrefix("BLOB"))
        XCTAssertNil(SQLiteValue.blob(Data()).editableText)
    }

    func testParsesLsofFieldOutput() {
        let users = DatabaseUsage.parse("p123\ncnode\nf4\np456\ncpython3\np123\ncnode\n")
        XCTAssertEqual(users, [DatabaseUser(pid: 123, command: "node"), DatabaseUser(pid: 456, command: "python3")])
    }
}
