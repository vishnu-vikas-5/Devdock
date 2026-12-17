import SwiftUI
import DevdockCore

struct PortsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var ports: PortsModel
    @State private var filter = ""

    private var visible: [PortEntry] {
        let query = filter.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return ports.entries }
        return ports.entries.filter { entry in
            String(entry.port).contains(query)
                || entry.processName.lowercased().contains(query)
                || (entry.detectedProjectName?.lowercased().contains(query) ?? false)
                || (model.name(for: entry)?.name.contains(query) ?? false)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Filter by port, process or project", text: $filter)
                    .textFieldStyle(.plain)
                Text("\(ports.entries.count) listening")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            Divider()

            if let error = ports.lastError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(10)
            }

            if visible.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "powerplug").font(.title2).foregroundStyle(.secondary)
                    Text(ports.entries.isEmpty ? "Nothing is listening on a TCP port." : "No matches.")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(visible) { entry in
                            PortRowView(entry: entry)
                            Divider().padding(.leading, 14)
                        }
                    }
                }
            }
        }
    }
}

struct PortRowView: View {
    let entry: PortEntry

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var ports: PortsModel
    @State private var isNaming = false
    @State private var draftName = ""
    @State private var copied = false

    private var friendlyName: PortName? { model.name(for: entry) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(String(entry.port))
                    .font(.system(.title3, design: .monospaced).weight(.semibold))
                    .frame(minWidth: 56, alignment: .leading)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(friendlyName?.name ?? entry.detectedProjectName ?? entry.processName)
                            .font(.body.weight(.medium))
                            .lineLimit(1)
                        if friendlyName != nil {
                            Text(".localhost")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        if entry.socket.isLoopbackOnly == false {
                            Image(systemName: "globe")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .help("Listening on all interfaces: reachable from other devices on your network.")
                        }
                    }
                    Text(details)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(entry.workingDirectory ?? "Working directory not readable")
                }

                Spacer(minLength: 4)
                actions
            }

            if isNaming {
                HStack {
                    TextField("name, e.g. api", text: $draftName)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(saveName)
                    Text(".localhost").font(.caption.monospaced()).foregroundStyle(.secondary)
                    Button("Save", action: saveName).keyboardShortcut(.defaultAction)
                    if friendlyName != nil {
                        Button("Remove") {
                            model.removeName(for: entry)
                            isNaming = false
                        }
                    }
                    Button("Cancel") { isNaming = false }
                }
                .controlSize(.small)
                .padding(.leading, 66)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Open \(model.url(for: entry).absoluteString)") { ports.open(model.url(for: entry)) }
            Button("Copy URL") { ports.copy(model.url(for: entry)) }
            Button("Copy PID") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(String(entry.pid), forType: .string)
            }
            if let cwd = entry.workingDirectory {
                Button("Show folder in Finder") {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: cwd)
                }
            }
        }
    }

    private var details: String {
        var parts = ["\(entry.processName)", "PID \(entry.pid)"]
        if let uptime = entry.uptime { parts.append("up \(UptimeFormatter.string(from: uptime))") }
        if let cwd = entry.workingDirectory {
            parts.append((cwd as NSString).abbreviatingWithTildeInPath)
        }
        return parts.joined(separator: " · ")
    }

    private var actions: some View {
        HStack(spacing: 2) {
            iconButton("safari", help: "Open \(model.url(for: entry).absoluteString)") {
                ports.open(model.url(for: entry))
            }
            iconButton(copied ? "checkmark" : "doc.on.doc", help: "Copy URL") {
                ports.copy(model.url(for: entry))
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
            }
            iconButton("tag", help: "Name this server (\u{2192} name.localhost)") {
                draftName = friendlyName?.name
                    ?? entry.detectedProjectName.flatMap(PortName.sanitize)
                    ?? ""
                isNaming.toggle()
            }
            if ports.stopping.contains(entry.pid) {
                ProgressView().controlSize(.small).frame(width: 24, height: 24)
            } else {
                iconButton("xmark.circle", help: "Stop process (SIGTERM, then SIGKILL after 3s)", tint: .red) {
                    ports.stop(entry)
                }
            }
        }
    }

    private func iconButton(_ symbol: String, help: String, tint: Color? = nil,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 24, height: 24)
                .foregroundStyle(tint ?? Color.primary)
        }
        .buttonStyle(.borderless)
        .help(help)
    }

    private func saveName() {
        if model.setName(draftName, for: entry) {
            isNaming = false
        } else {
            NSSound.beep()
        }
    }
}
