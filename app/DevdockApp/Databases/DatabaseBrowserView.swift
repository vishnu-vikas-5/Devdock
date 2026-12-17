import SwiftUI
import AppKit
import DevdockCore

/// The window for one database: tables on the left, rows on the right,
/// and a read-only SQL box.
struct DatabaseBrowserView: View {
    @StateObject private var model: DatabaseBrowserModel

    @State private var mode: Mode = .rows
    @State private var selectedCell: CellRef?
    @State private var selectedQueryCell: CellRef?
    @State private var editing: CellEdit?
    @State private var inserting = false

    enum Mode: String, CaseIterable, Identifiable {
        case rows = "Rows"
        case sql = "SQL"
        var id: String { rawValue }
    }

    init(url: URL) {
        _model = StateObject(wrappedValue: DatabaseBrowserModel(url: url))
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 170, ideal: 210, max: 320)
        } detail: {
            VStack(spacing: 0) {
                editingBar
                Divider()
                toolbarRow
                Divider()
                switch mode {
                case .rows: rowsContent
                case .sql: sqlContent
                }
                if let message = model.errorMessage {
                    Divider()
                    HStack(alignment: .top) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(message).font(.callout).textSelection(.enabled)
                        Spacer()
                        Button {
                            model.errorMessage = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.borderless)
                        .help("Dismiss")
                    }
                    .padding(10)
                }
            }
        }
        .frame(minWidth: 760, minHeight: 460)
        .onAppear { model.load() }
        .onDisappear { model.close() }
        .onChange(of: model.selectedTableName) { _ in selectedCell = nil }
        .sheet(item: $editing) { edit in
            CellEditorView(edit: edit) { value in
                model.update(info: edit.info, key: edit.key, column: edit.column.name, to: value)
            }
        }
        .sheet(isPresented: $inserting) {
            if let info = model.page?.info {
                InsertRowView(info: info) { values in
                    model.insert(info: info, values: values)
                }
            }
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        List(selection: $model.selectedTableName) {
            let tables = model.tables.filter { $0.kind == .table }
            let views = model.tables.filter { $0.kind == .view }
            Section("Tables") {
                ForEach(tables) { table in
                    Label(table.name, systemImage: "tablecells").tag(table.name)
                }
            }
            if !views.isEmpty {
                Section("Views") {
                    ForEach(views) { view in
                        Label(view.name, systemImage: "eye").tag(view.name)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    // MARK: Editing bar

    @ViewBuilder
    private var editingBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.isEditing {
                HStack(spacing: 8) {
                    Image(systemName: "pencil.circle.fill").foregroundStyle(.orange)
                    Text("Editing. Each change is saved to the file right away.")
                        .font(.callout)
                    Spacer()
                    if model.lastBackup != nil {
                        Button("Show Backup") { model.showBackupInFinder() }
                    }
                    Button("Stop Editing") { model.stopEditing() }
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill").foregroundStyle(.secondary)
                    Text(model.isFileWritable
                         ? "Read-only. Devdock backs up the file before you edit it."
                         : "Read-only. You don't have permission to change this file.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Enable Editing…") { model.enableEditing() }
                        .disabled(!model.isFileWritable || model.tables.isEmpty)
                }
            }
            if !model.users.isEmpty {
                Label("Open in \(model.users.map { "\($0.command) (PID \($0.pid))" }.joined(separator: ", ")).",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(model.isEditing ? Color.orange.opacity(0.08) : Color.clear)
    }

    // MARK: Toolbar

    private var toolbarRow: some View {
        HStack(spacing: 8) {
            Picker("", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 120)

            if mode == .rows {
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Filter rows, then press Return", text: $model.filter)
                        .textFieldStyle(.plain)
                        .onSubmit { model.applyFilter() }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.1)))
                .frame(maxWidth: 260)

                Spacer()

                if model.isEditing, let info = model.page?.info {
                    if info.table.kind == .table {
                        Button {
                            inserting = true
                        } label: {
                            Label("Add Row…", systemImage: "plus")
                        }
                    }
                    Button(role: .destructive) {
                        model.deleteSelectedRows()
                    } label: {
                        Label(model.selectedRows.isEmpty ? "Delete…" : "Delete \(model.selectedRows.count)…",
                              systemImage: "trash")
                    }
                    .disabled(model.selectedRows.isEmpty || !info.isEditable)
                }
            } else {
                Spacer()
                Button("Run") { model.runQuery() }
                    .keyboardShortcut(.return, modifiers: .command)
            }

            if model.isBusy {
                ProgressView().controlSize(.small)
            }
            Button {
                model.reload()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("Reload from disk")
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    // MARK: Rows

    @ViewBuilder
    private var rowsContent: some View {
        if let page = model.page {
            let info = page.info
            if model.isEditing, let reason = info.notEditableReason {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if page.rows.isEmpty {
                Text(model.appliedFilter.isEmpty ? "\(info.table.name) has no rows." : "No rows match.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                DataGridView(columns: info.columns.map(\.name),
                             columnTypes: info.columns.map(\.declaredType),
                             rows: page.rows.map(\.values),
                             rowIDs: model.isEditing && info.isEditable ? page.rows.map(\.id) : nil,
                             selectedRows: $model.selectedRows,
                             sort: model.sort,
                             onSort: { model.toggleSort($0) },
                             selectedCell: $selectedCell,
                             onDoubleClick: { beginEdit($0, in: page) })
                if let cell = selectedCell, let row = page.rows[safe: cell.row],
                   let value = row.values[safe: cell.column], let column = info.columns[safe: cell.column] {
                    Divider()
                    CellInspector(column: column.name, value: value,
                                  canEdit: model.isEditing && row.key != nil && !column.isGenerated,
                                  onEdit: { beginEdit(cell, in: page) })
                }
            }
            Divider()
            HStack {
                Text(rangeText(page))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    selectedCell = nil
                    model.previousPage()
                } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(!model.canGoBack)
                Button {
                    selectedCell = nil
                    model.nextPage()
                } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(!model.canGoForward)
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        } else if model.tables.isEmpty && !model.isBusy {
            Text("This database has no tables.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func rangeText(_ page: TablePage) -> String {
        let total = page.totalRows.formatted()
        let suffix = model.appliedFilter.isEmpty ? "" : " matching"
        guard !page.rows.isEmpty else { return "0 of \(total)\(suffix)" }
        let first = (page.offset + 1).formatted()
        let last = (page.offset + page.rows.count).formatted()
        return "Rows \(first)–\(last) of \(total)\(suffix)"
    }

    /// Opens the cell editor when editing is on and the row can be found again.
    private func beginEdit(_ cell: CellRef, in page: TablePage) {
        guard model.isEditing,
              let row = page.rows[safe: cell.row], let key = row.key,
              let column = page.info.columns[safe: cell.column], !column.isGenerated,
              let value = row.values[safe: cell.column] else { return }
        editing = CellEdit(info: page.info, key: key, column: column, original: value)
    }

    // MARK: SQL

    private var sqlContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextEditor(text: $model.queryText)
                .font(.system(.body, design: .monospaced))
                .frame(height: 110)
                .padding(6)
            HStack {
                Text("Reads only: SELECT, EXPLAIN and read-only PRAGMA statements, up to 1,000 rows. ⌘↩ runs it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
            Divider()
            if let result = model.queryResult {
                if result.columns.isEmpty {
                    Text("The statement returned nothing.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    DataGridView(columns: result.columns,
                                 rows: result.rows,
                                 selectedRows: .constant([]),
                                 selectedCell: $selectedQueryCell)
                    if let cell = selectedQueryCell, let row = result.rows[safe: cell.row],
                       let value = row[safe: cell.column], let name = result.columns[safe: cell.column] {
                        Divider()
                        CellInspector(column: name, value: value)
                    }
                    Divider()
                    Text("\(result.rows.count.formatted()) \(result.rows.count == 1 ? "row" : "rows")\(result.truncated ? " (stopped at 1,000)" : "")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                }
            } else {
                Text("Results appear here.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: model.queryResult?.rows.count) { _ in selectedQueryCell = nil }
    }
}
