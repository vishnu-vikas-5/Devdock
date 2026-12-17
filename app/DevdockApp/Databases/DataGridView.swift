import SwiftUI
import AppKit
import DevdockCore

/// A cell position in a `DataGridView`: row index in `rows`, column index.
struct CellRef: Hashable {
    let row: Int
    let column: Int
}

/// A scrolling grid of SQLite values with a pinned header.
///
/// Column counts vary per table, which SwiftUI's `Table` can't do on macOS
/// 13, so this lays out fixed-width cells itself. Pages are at most a few
/// hundred rows, and `LazyVStack` only builds the rows on screen.
struct DataGridView: View {
    let columns: [String]
    var columnTypes: [String]? = nil
    let rows: [[SQLiteValue]]
    /// Row ids for the tick boxes; nil hides them.
    var rowIDs: [Int]? = nil
    @Binding var selectedRows: Set<Int>
    var sort: ColumnSort? = nil
    var onSort: ((String) -> Void)? = nil
    @Binding var selectedCell: CellRef?
    var onDoubleClick: ((CellRef) -> Void)? = nil

    static let columnWidth: CGFloat = 170
    static let checkboxWidth: CGFloat = 30

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, values in
                        row(index, values)
                    }
                } header: {
                    header
                }
            }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 0) {
            if rowIDs != nil {
                allCheckbox.frame(width: Self.checkboxWidth)
            }
            ForEach(Array(columns.enumerated()), id: \.offset) { index, name in
                Button {
                    onSort?(name)
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 3) {
                            Text(name)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            if let sort, sort.column == name {
                                Image(systemName: sort.ascending ? "chevron.up" : "chevron.down")
                                    .font(.caption2)
                            }
                        }
                        if let type = columnTypes?[safe: index], !type.isEmpty {
                            Text(type)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(width: Self.columnWidth, alignment: .leading)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(onSort == nil)
                .help(onSort == nil ? name : "Sort by \(name)")
                .overlay(alignment: .trailing) { columnRule }
            }
        }
        .background(.bar)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.secondary.opacity(0.3)).frame(height: 1)
        }
    }

    private var allCheckbox: some View {
        let ids = Set(rowIDs ?? [])
        return Toggle("", isOn: Binding(
            get: { !ids.isEmpty && ids.isSubset(of: selectedRows) },
            set: { selectedRows = $0 ? selectedRows.union(ids) : selectedRows.subtracting(ids) }))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .help("Select all rows on this page")
    }

    // MARK: Rows

    private func row(_ index: Int, _ values: [SQLiteValue]) -> some View {
        let id = rowIDs?[safe: index]
        let isSelected = id.map { selectedRows.contains($0) } ?? false
        return HStack(spacing: 0) {
            if let id {
                Toggle("", isOn: Binding(
                    get: { selectedRows.contains(id) },
                    set: { on in
                        if on { selectedRows.insert(id) } else { selectedRows.remove(id) }
                    }))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .frame(width: Self.checkboxWidth)
            }
            ForEach(Array(values.enumerated()), id: \.offset) { column, value in
                cell(value, CellRef(row: index, column: column))
            }
        }
        .background(isSelected ? Color.accentColor.opacity(0.15)
                    : (index.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.035)))
    }

    private func cell(_ value: SQLiteValue, _ ref: CellRef) -> some View {
        Text(value.displayText(limit: 120))
            .font(.system(.callout, design: .monospaced))
            .italic(value.isNull)
            .foregroundStyle(value.isNull ? Color.secondary : Color.primary)
            .lineLimit(1)
            .frame(width: Self.columnWidth, alignment: .leading)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(selectedCell == ref ? Color.accentColor.opacity(0.28) : Color.clear)
            .overlay(alignment: .trailing) { columnRule }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { onDoubleClick?(ref) }
            .simultaneousGesture(TapGesture().onEnded { selectedCell = ref })
    }

    private var columnRule: some View {
        Rectangle().fill(Color.secondary.opacity(0.15)).frame(width: 1)
    }
}

/// Shows the full value of the selected cell, which the grid cuts to one line.
struct CellInspector: View {
    let column: String
    let value: SQLiteValue
    var canEdit = false
    var onEdit: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(column).font(.caption.weight(.semibold))
                Text(value.typeName).font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(value.editableText ?? value.displayText(), forType: .string)
                }
                .disabled(value.isNull)
                if canEdit, let onEdit {
                    Button("Edit…", action: onEdit)
                }
            }
            .buttonStyle(.borderless)
            ScrollView {
                Text(value.editableText.map { value.isNull ? "NULL" : $0 } ?? value.displayText())
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(value.isNull ? .secondary : .primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 80)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
