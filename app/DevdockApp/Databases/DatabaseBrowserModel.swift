import Foundation
import AppKit
import DevdockCore

/// State for one database window.
///
/// The file is opened read-only. Editing is a deliberate step: Devdock asks
/// first (naming any process that has the file open), copies the whole
/// database to ~/Library/Application Support/Devdock/Backups, and only then
/// reopens it read-write. Each change is its own transaction.
///
/// Logs name the file and table only. Cell values are never logged.
@MainActor
final class DatabaseBrowserModel: ObservableObject {
    let url: URL
    let pageSize = 100

    @Published private(set) var tables: [DatabaseTable] = []
    @Published var selectedTableName: String? {
        didSet {
            guard selectedTableName != oldValue else { return }
            offset = 0
            sort = nil
            filter = ""
            appliedFilter = ""
            selectedRows = []
            page = nil
            loadPage()
        }
    }
    @Published private(set) var page: TablePage?
    @Published private(set) var offset = 0
    @Published var filter = ""
    @Published private(set) var appliedFilter = ""
    @Published private(set) var sort: ColumnSort?
    /// `DatabaseRow.id`s of rows ticked for deletion.
    @Published var selectedRows: Set<Int> = []

    @Published private(set) var isEditing = false
    @Published private(set) var lastBackup: URL?
    @Published private(set) var users: [DatabaseUser] = []
    @Published private(set) var isBusy = false
    @Published var errorMessage: String?

    @Published var queryText = ""
    @Published private(set) var queryResult: QueryResult?

    private var database: SQLiteDatabase?
    private let backups = DatabaseBackups()
    private var pageRequest = 0

    init(url: URL) {
        self.url = url
    }

    var name: String { url.lastPathComponent }

    /// Writing needs the file and its folder (for the journal or WAL file).
    var isFileWritable: Bool {
        let fm = FileManager.default
        return fm.isWritableFile(atPath: url.path)
            && fm.isWritableFile(atPath: url.deletingLastPathComponent().path)
    }

    var selectedTable: DatabaseTable? {
        tables.first { $0.name == selectedTableName }
    }

    // MARK: Opening and closing

    func load() {
        let url = self.url
        run({
            let db = try SQLiteDatabase(url: url, readOnly: true)
            return (db, try db.tables())
        }, then: { (opened: (SQLiteDatabase, [DatabaseTable])) in
            self.database?.close()
            self.database = opened.0
            self.tables = opened.1
            Log.databases.info("Opened \(url.lastPathComponent, privacy: .private) read-only")
            if let current = self.selectedTableName, opened.1.contains(where: { $0.name == current }) {
                self.loadPage()
            } else {
                self.selectedTableName = opened.1.first(where: { $0.kind == .table })?.name ?? opened.1.first?.name
            }
        })
        refreshUsers()
    }

    func close() {
        database?.close()
        database = nil
        isEditing = false
    }

    /// Re-reads the table list and the current page, for changes made by
    /// other programs.
    func reload() {
        guard let db = database else { return load() }
        run({ try db.tables() }, then: { tables in
            self.tables = tables
            if self.selectedTable == nil {
                self.selectedTableName = tables.first?.name
            } else {
                self.loadPage()
            }
        })
        refreshUsers()
    }

    func refreshUsers() {
        let path = url.path
        Task.detached(priority: .utility) {
            let users = DatabaseUsage.users(of: path)
            await MainActor.run { self.users = users }
        }
    }

    // MARK: Paging, filter, sort

    func loadPage() {
        guard let db = database, let table = selectedTable else { return }
        let offset = self.offset
        let limit = pageSize
        let filter = appliedFilter
        let sort = self.sort
        pageRequest += 1
        let request = pageRequest
        run({
            try db.page(of: table, offset: offset, limit: limit, filter: filter, sort: sort)
        }, then: { page in
            // Ignore answers to requests that were overtaken by newer ones.
            guard request == self.pageRequest else { return }
            self.page = page
            self.selectedRows = self.selectedRows.filter { id in page.rows.contains { $0.id == id } }
        })
    }

    func applyFilter() {
        appliedFilter = filter.trimmingCharacters(in: .whitespaces)
        offset = 0
        loadPage()
    }

    /// Ascending, then descending, then back to the table's natural order.
    func toggleSort(_ column: String) {
        if let sort, sort.column == column {
            self.sort = sort.ascending ? ColumnSort(column: column, ascending: false) : nil
        } else {
            sort = ColumnSort(column: column, ascending: true)
        }
        offset = 0
        loadPage()
    }

    var canGoBack: Bool { offset > 0 }
    var canGoForward: Bool { page.map { offset + $0.rows.count < $0.totalRows } ?? false }

    func nextPage() {
        guard canGoForward else { return }
        offset += pageSize
        loadPage()
    }

    func previousPage() {
        guard canGoBack else { return }
        offset = max(0, offset - pageSize)
        loadPage()
    }

    // MARK: Editing

    func enableEditing() {
        guard !isEditing, let readOnly = database else { return }
        guard isFileWritable else {
            errorMessage = "You don't have permission to change \(name) or its folder, so it stays read-only."
            return
        }
        var message = "Devdock first saves a copy of the whole database to ~/Library/Application Support/Devdock/Backups (the newest 5 copies are kept). Each change you make is then written right away, in its own transaction."
        if !users.isEmpty {
            let list = users.map { "\($0.command) (PID \($0.pid))" }.joined(separator: ", ")
            message += "\n\n\(name) is open in \(list). If that program keeps data in memory, it may overwrite your changes or not see them until it restarts. Stopping it first is safest."
        }
        guard Panels.confirm(title: "Edit \(name)?", message: message, confirmTitle: "Back Up and Edit") else { return }

        let url = self.url
        let backups = self.backups
        run({
            let backup = try backups.makeBackup(of: readOnly)
            let writable = try SQLiteDatabase(url: url, readOnly: false)
            return (backup, writable)
        }, then: { (result: (URL, SQLiteDatabase)) in
            self.database?.close()
            self.database = result.1
            self.lastBackup = result.0
            self.isEditing = true
            Log.databases.info("Backed up \(url.lastPathComponent, privacy: .private) and opened it for editing")
        })
    }

    func stopEditing() {
        guard isEditing else { return }
        let url = self.url
        run({ try SQLiteDatabase(url: url, readOnly: true) }, then: { db in
            self.database?.close()
            self.database = db
            self.isEditing = false
            self.selectedRows = []
        })
    }

    func update(info: TableInfo, key: RowKey, column: String, to value: SQLiteValue) {
        guard isEditing, let db = database else { return }
        run({ try db.update(info, key: key, column: column, to: value) }, then: { _ in
            Log.databases.info("Updated a row in \(info.table.name, privacy: .private)")
            self.loadPage()
        })
    }

    func insert(info: TableInfo, values: [String: SQLiteValue]) {
        guard isEditing, let db = database else { return }
        run({ try db.insert(info, values: values) }, then: { _ in
            Log.databases.info("Inserted a row into \(info.table.name, privacy: .private)")
            self.loadPage()
        })
    }

    func deleteSelectedRows() {
        guard isEditing, let db = database, let page else { return }
        let keys = page.rows.filter { selectedRows.contains($0.id) }.compactMap(\.key)
        guard !keys.isEmpty else { return }
        let count = keys.count
        let table = page.info.table.name
        var message = "This can't be undone in Devdock."
        if let lastBackup {
            message += " The backup made when you started editing (\(lastBackup.lastPathComponent)) still has these rows."
        }
        guard Panels.confirm(title: "Delete \(count) \(count == 1 ? "row" : "rows") from \(table)?",
                             message: message, confirmTitle: "Delete", destructive: true) else { return }
        let info = page.info
        run({ try db.delete(info, keys: keys) }, then: { _ in
            Log.databases.info("Deleted \(count, privacy: .public) rows from \(table, privacy: .private)")
            self.selectedRows = []
            self.loadPage()
        })
    }

    func showBackupInFinder() {
        guard let lastBackup else { return }
        NSWorkspace.shared.activateFileViewerSelecting([lastBackup])
    }

    // MARK: SQL

    func runQuery() {
        guard let db = database else { return }
        let sql = queryText
        guard !sql.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        run({ try db.query(sql) }, then: { result in
            self.queryResult = result
        })
    }

    // MARK: Background work

    /// Runs `work` off the main thread, then `then` on it. Errors go to
    /// `errorMessage`; they come from SQLite or the file system and
    /// describe the problem, not the data.
    private func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T,
                        then: @escaping @MainActor (T) -> Void) {
        isBusy = true
        errorMessage = nil
        Task.detached(priority: .userInitiated) {
            let result = Result { try work() }
            await MainActor.run {
                self.isBusy = false
                switch result {
                case .success(let value):
                    then(value)
                case .failure(let error):
                    self.errorMessage = error.localizedDescription
                    Log.databases.error("Database action failed in \(self.name, privacy: .private)")
                }
            }
        }
    }
}
