import SwiftUI
import DevdockCore

/// What the cell editor sheet is editing. It keeps the row's key and the
/// table info from when the edit started, so a page reload underneath
/// can't redirect the write to another row.
struct CellEdit: Identifiable {
    let id = UUID()
    let info: TableInfo
    let key: RowKey
    let column: DatabaseColumn
    let original: SQLiteValue
}

/// Edits one cell. Text typed for an INTEGER, REAL or NUMERIC column is
/// stored as a number by SQLite's type affinity, as if typed in SQL.
struct CellEditorView: View {
    let edit: CellEdit
    let onSave: (SQLiteValue) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var isNull: Bool

    init(edit: CellEdit, onSave: @escaping (SQLiteValue) -> Void) {
        self.edit = edit
        self.onSave = onSave
        _text = State(initialValue: edit.original.editableText ?? "")
        _isNull = State(initialValue: edit.original.isNull)
    }

    private var isBlob: Bool {
        if case .blob = edit.original { return true }
        return false
    }

    private var isUnchanged: Bool {
        if isNull { return edit.original.isNull }
        return !edit.original.isNull && !isBlob && edit.original.editableText == text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Edit \(edit.column.name)").font(.headline)
                Text("\(edit.info.table.name) · declared \(edit.column.declaredType.isEmpty ? "without a type" : edit.column.declaredType) · now \(edit.original.typeName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if isBlob {
                Text("This cell holds binary data, which can't be edited as text. You can set it to NULL, or type text to replace it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            TextEditor(text: $text)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 140)
                .disabled(isNull)
                .opacity(isNull ? 0.5 : 1)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))

            HStack {
                Toggle("NULL", isOn: $isNull)
                    .toggleStyle(.checkbox)
                    .disabled(edit.column.notNull && !edit.original.isNull)
                if edit.column.notNull {
                    Text("This column can't be NULL.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    if !isUnchanged { onSave(isNull ? .null : .text(text)) }
                    dismiss()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(isBlob && !isNull && text.isEmpty)
            }
        }
        .padding(16)
        .frame(width: 460)
    }
}

/// Adds one row. Empty fields are left out of the INSERT, so the column's
/// DEFAULT applies (or NULL when it has none).
struct InsertRowView: View {
    let info: TableInfo
    let onInsert: ([String: SQLiteValue]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var texts: [String: String] = [:]
    @State private var nulls: Set<String> = []

    private var columns: [DatabaseColumn] { info.columns.filter { !$0.isGenerated } }

    private func placeholder(_ column: DatabaseColumn) -> String {
        if let defaultSQL = column.defaultSQL { return "default: \(defaultSQL)" }
        if info.rowIDAlias != nil, column.primaryKeyIndex == 1, info.primaryKeyColumns.count == 1,
           column.declaredType.uppercased() == "INTEGER" {
            return "automatic"
        }
        return column.notNull ? "required" : "NULL"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Add a row to \(info.table.name)").font(.headline)
                Text("Leave a field empty to use the column's default.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(columns) { column in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(column.name).lineLimit(1)
                                Text(column.declaredType.isEmpty ? "any" : column.declaredType)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 140, alignment: .leading)
                            TextField(placeholder(column), text: Binding(
                                get: { texts[column.name] ?? "" },
                                set: { texts[column.name] = $0 }))
                                .textFieldStyle(.roundedBorder)
                                .disabled(nulls.contains(column.name))
                            Toggle("NULL", isOn: Binding(
                                get: { nulls.contains(column.name) },
                                set: { on in
                                    if on { nulls.insert(column.name) } else { nulls.remove(column.name) }
                                }))
                                .toggleStyle(.checkbox)
                                .disabled(column.notNull)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(maxHeight: 360)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add Row") {
                    var values: [String: SQLiteValue] = [:]
                    for column in columns {
                        if nulls.contains(column.name) {
                            values[column.name] = .null
                        } else if let text = texts[column.name], !text.isEmpty {
                            values[column.name] = .text(text)
                        }
                    }
                    onInsert(values)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 520)
    }
}
