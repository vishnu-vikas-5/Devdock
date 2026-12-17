import SwiftUI
import AppKit
import DevdockCore

/// The Databases tab: every SQLite file Devdock found, grouped by folder.
/// Opening one shows it in its own window (see `DatabaseBrowserView`).
struct DatabasesView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var databases: DatabasesModel
    @State private var filter = ""

    private var visible: [DatabaseFolder] {
        let query = filter.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return databases.folders }
        return databases.folders.compactMap { folder in
            if folder.path.lowercased().contains(query) { return folder }
            let files = folder.files.filter { $0.name.lowercased().contains(query) }
            return files.isEmpty ? nil : DatabaseFolder(path: folder.path, files: files)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()

            if !databases.truncatedRoots.isEmpty {
                Label("Stopped early in \(databases.truncatedRoots.map(Self.abbreviate).joined(separator: ", ")): too many files. Add a smaller folder instead.",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(10)
                Divider()
            }

            if visible.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        ForEach(visible) { folder in
                            Section {
                                ForEach(folder.files) { file in
                                    DatabaseFileRow(file: file)
                                    Divider().padding(.leading, 14)
                                }
                            } header: {
                                FolderHeader(path: folder.path, count: folder.files.count)
                            }
                        }
                    }
                }
            }
        }
        .onAppear { model.rescanDatabases() }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Filter by folder or file", text: $filter)
                .textFieldStyle(.plain)
            if databases.isScanning {
                ProgressView().controlSize(.small)
            } else {
                Text("\(databases.fileCount) found")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button {
                model.rescanDatabases()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("Search again")
            .disabled(databases.isScanning)

            Menu {
                Button("Add a folder to search…") { model.addDatabaseFolder() }
                if !model.settings.databaseFolders.isEmpty {
                    Divider()
                    ForEach(model.settings.databaseFolders, id: \.self) { path in
                        Button("Stop searching \(Self.abbreviate(path))") { model.removeDatabaseFolder(path) }
                    }
                }
                Divider()
                Text("Also searched: Vault projects and folders of running servers")
            } label: {
                Image(systemName: "folder.badge.plus")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Choose where to look")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: 8) {
            if databases.isScanning && databases.folders.isEmpty {
                ProgressView()
                Text("Looking for SQLite files…").foregroundStyle(.secondary)
            } else {
                Image(systemName: "cylinder.split.1x2").font(.title2).foregroundStyle(.secondary)
                Text(databases.folders.isEmpty ? "No SQLite databases found." : "No matches.")
                    .foregroundStyle(.secondary)
                if databases.folders.isEmpty {
                    Text("Devdock looks in your Vault projects, the folders of running servers and any folder you add.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 320)
                    Button("Add a folder…") { model.addDatabaseFolder() }
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    static func abbreviate(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}

private struct FolderHeader: View {
    let path: String
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder")
            Text(DatabasesView.abbreviate(path))
                .lineLimit(1)
                .truncationMode(.head)
            Spacer()
            Text("\(count)")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .contextMenu {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
        }
    }
}

private struct DatabaseFileRow: View {
    let file: DatabaseFile

    private var details: String {
        var parts = [ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file)]
        if let modified = file.modified {
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .short
            parts.append("changed " + formatter.localizedString(for: modified, relativeTo: Date()))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "cylinder.split.1x2")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(file.name)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    if file.hasWAL {
                        Text("WAL")
                            .font(.caption2)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.secondary.opacity(0.18)))
                            .help("This database uses write-ahead logging. Devdock reads it through SQLite, so recent changes in the -wal file are included.")
                    }
                }
                Text(details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open") { DatabaseWindows.open(file.url) }
                .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { DatabaseWindows.open(file.url) }
        .contextMenu {
            Button("Open") { DatabaseWindows.open(file.url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(file.path, forType: .string)
            }
        }
    }
}
