import SwiftUI
import DevdockCore

struct PreferencesView: View {
    @EnvironmentObject private var model: AppModel
    @State private var proxyPortText = ""

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            proxy.tabItem { Label("Proxy", systemImage: "network") }
            databases.tabItem { Label("Databases", systemImage: "cylinder.split.1x2") }
        }
        .frame(width: 480, height: 360)
        .onAppear { proxyPortText = String(model.settings.proxyPort) }
    }

    private var general: some View {
        Form {
            Toggle("Launch Devdock at login", isOn: $model.settings.launchAtLogin)
            if let error = model.launchAtLoginError {
                Text(error).font(.caption).foregroundStyle(.orange)
            }

            LabeledContent("Refresh ports every") {
                HStack {
                    Slider(value: $model.settings.refreshInterval,
                           in: AppSettings.refreshIntervalRange, step: 1)
                        .frame(width: 180)
                    Text("\(Int(model.settings.refreshInterval)) s")
                        .monospacedDigit()
                        .frame(width: 36, alignment: .trailing)
                }
            }

            Section {
                Text("Settings are saved in ~/Library/Application Support/Devdock/settings.json. Vault values are stored encrypted in vault.json there; the key is in your Keychain.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var proxy: some View {
        Form {
            Toggle("Run the .localhost proxy", isOn: $model.settings.proxyEnabled)

            LabeledContent("Listen on port") {
                HStack {
                    TextField("80", text: $proxyPortText)
                        .frame(width: 70)
                        .onSubmit(applyPort)
                    Button("Apply", action: applyPort)
                }
            }
            Text(portHint)
                .font(.caption)
                .foregroundStyle(.secondary)

            statusRow

            Section("Named servers") {
                if model.settings.portNames.isEmpty {
                    Text("Name a server from the Ports tab with the tag button.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.settings.portNames) { name in
                        HStack {
                            Text(model.settings.url(forName: name.name)?.absoluteString ?? name.name)
                                .font(.system(.body, design: .monospaced))
                            Spacer()
                            Text("→ \(model.routeTable.port(forName: name.name) ?? name.lastKnownPort)")
                                .foregroundStyle(.secondary)
                            Button {
                                model.settings.portNames.removeAll { $0.name == name.name }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                        }
                        .help(name.projectPath ?? "Follows port \(name.lastKnownPort)")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var databases: some View {
        Form {
            Section("Also search these folders") {
                if model.settings.databaseFolders.isEmpty {
                    Text("None yet. Devdock already searches your Vault projects and the folders of running servers.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.settings.databaseFolders, id: \.self) { path in
                        HStack {
                            Text((path as NSString).abbreviatingWithTildeInPath)
                                .lineLimit(1)
                                .truncationMode(.head)
                            Spacer()
                            Button {
                                model.removeDatabaseFolder(path)
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                Button("Add a Folder…") { model.addDatabaseFolder() }
            }
            Section {
                Text("Databases open read-only. Before the first edit in a window, Devdock copies the file to ~/Library/Application Support/Devdock/Backups and keeps the newest 5 copies of each database.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var statusRow: some View {
        switch model.proxyStatus {
        case .running(let port):
            Label("Running on 127.0.0.1:\(port) and [::1]:\(port)", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .stopped:
            Label("Stopped", systemImage: "pause.circle")
                .foregroundStyle(.secondary)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 4) {
                Label("Not running", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(message).font(.caption)
                Text("Another app (for example a local web server) may already use this port. Try 8080.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var portHint: String {
        model.settings.proxyPort == 80
            ? "Port 80 gives clean URLs like http://api.localhost."
            : "URLs include the port, like http://api.localhost:\(model.settings.proxyPort)."
    }

    private func applyPort() {
        guard let port = Int(proxyPortText.trimmingCharacters(in: .whitespaces)), (1...65_535).contains(port) else {
            proxyPortText = String(model.settings.proxyPort)
            NSSound.beep()
            return
        }
        model.settings.proxyPort = port
    }
}
