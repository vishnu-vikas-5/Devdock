import Foundation
import Combine
import DevdockCore
import DevdockProxy

/// Owns the app's state: settings, the Ports, Vault and Databases models and the proxy.
@MainActor
final class AppModel: ObservableObject {
    @Published var settings: AppSettings {
        didSet { settingsChanged(from: oldValue) }
    }
    @Published var selectedTab: Tab = .ports
    @Published private(set) var proxyStatus: ProxyStatus = .stopped
    @Published var launchAtLoginError: String?

    enum Tab: String, CaseIterable, Identifiable {
        case ports = "Ports"
        case vault = "Vault"
        case databases = "Databases"
        var id: String { rawValue }
    }

    enum ProxyStatus: Equatable {
        case stopped
        case running(port: Int)
        case failed(String)
    }

    let settingsStore: SettingsStore
    let routeTable = RouteTable()
    let ports: PortsModel
    let vault: VaultModel
    let databases: DatabasesModel
    let authenticator = Authenticator()

    private let proxy: LocalhostProxy
    private var cancellables: Set<AnyCancellable> = []

    init() {
        let store = SettingsStore()
        let loaded = store.load()
        settingsStore = store
        settings = loaded
        proxy = LocalhostProxy(routes: routeTable)
        ports = PortsModel(refreshInterval: loaded.refreshInterval)
        vault = VaultModel(store: VaultStore(keyProvider: KeychainKeyProvider()))
        databases = DatabasesModel()

        ports.onScan = { [weak self] entries in
            self?.updateRoutes(entries: entries)
        }
        // Re-publish child changes so the menu bar label updates.
        vault.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        // Re-scan for databases when a Vault project is linked or removed.
        vault.$projects
            .map { $0.map(\.path) }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.rescanDatabasesIfShown() }
            }
            .store(in: &cancellables)

        ports.start()
        vault.startMonitoring()
        applyProxySetting()
        // Keep the toggle in sync with what macOS actually has.
        if settings.launchAtLogin != LaunchAtLogin.isEnabled {
            settings.launchAtLogin = LaunchAtLogin.isEnabled
        }
    }

    var hasGitWarnings: Bool { vault.hasGitWarnings }

    // MARK: Port names

    func name(for entry: PortEntry) -> PortName? {
        RouteResolver.name(for: entry, in: settings.portNames)
    }

    /// Names an entry. The name follows the project folder when known,
    /// so it survives the server moving to another port.
    func setName(_ raw: String, for entry: PortEntry) -> Bool {
        guard let name = PortName.sanitize(raw) else { return false }
        var names = settings.portNames
        // Drop this entry's old name and any other owner of the new name.
        if let old = RouteResolver.name(for: entry, in: names) {
            names.removeAll { $0.name == old.name }
        }
        names.removeAll { $0.name == name }
        names.append(PortName(name: name, projectPath: entry.workingDirectory, lastKnownPort: entry.port))
        names.sort { $0.name < $1.name }
        settings.portNames = names
        updateRoutes(entries: ports.entries)
        return true
    }

    func removeName(for entry: PortEntry) {
        guard let current = name(for: entry) else { return }
        settings.portNames.removeAll { $0.name == current.name }
        updateRoutes(entries: ports.entries)
    }

    /// The URL to open or copy for an entry: its stable name when the
    /// proxy is running, otherwise localhost:port.
    func url(for entry: PortEntry) -> URL {
        if case .running = proxyStatus, let name = name(for: entry),
           let url = settings.url(forName: name.name) {
            return url
        }
        return entry.localURL
    }

    private func updateRoutes(entries: [PortEntry]) {
        let routes = RouteResolver.resolve(names: settings.portNames, entries: entries)
        routeTable.replace(with: routes)

        // Remember where each named server last was, for when it's offline.
        var changed = false
        var names = settings.portNames
        for i in names.indices {
            if let port = routes[names[i].name], names[i].lastKnownPort != port,
               entries.contains(where: { $0.port == port }) {
                names[i].lastKnownPort = port
                changed = true
            }
        }
        if changed { settings.portNames = names }
    }

    // MARK: Databases

    /// Folders the Databases tab searches: ones you added, Vault projects,
    /// and the working directories of listening servers (inside your home folder).
    func databaseSearchRoots() -> [String] {
        DatabaseScanner.searchRoots(
            userFolders: settings.databaseFolders,
            projectFolders: vault.projects.map(\.path) + ports.entries.compactMap(\.workingDirectory))
    }

    func rescanDatabases() {
        databases.scan(roots: databaseSearchRoots())
    }

    private func rescanDatabasesIfShown() {
        if selectedTab == .databases { rescanDatabases() }
    }

    func addDatabaseFolder() {
        guard let url = Panels.chooseFolder(message: "Choose a folder to search for SQLite databases") else { return }
        let path = url.standardizedFileURL.path
        if !settings.databaseFolders.contains(path) {
            settings.databaseFolders.append(path)
        }
        rescanDatabases()
    }

    func removeDatabaseFolder(_ path: String) {
        settings.databaseFolders.removeAll { $0 == path }
        rescanDatabases()
    }

    // MARK: Settings side effects

    private func settingsChanged(from old: AppSettings) {
        do {
            try settingsStore.save(settings)
        } catch {
            Log.app.error("Saving settings failed: \(error.localizedDescription, privacy: .public)")
        }
        if old.refreshInterval != settings.refreshInterval {
            ports.refreshInterval = settings.refreshInterval
        }
        if old.proxyEnabled != settings.proxyEnabled || old.proxyPort != settings.proxyPort {
            applyProxySetting()
        }
        if old.launchAtLogin != settings.launchAtLogin, settings.launchAtLogin != LaunchAtLogin.isEnabled {
            do {
                try LaunchAtLogin.set(settings.launchAtLogin)
                launchAtLoginError = LaunchAtLogin.needsApproval
                    ? "Approve Devdock in System Settings > General > Login Items."
                    : nil
            } catch {
                launchAtLoginError = error.localizedDescription
            }
        }
    }

    func applyProxySetting() {
        let enabled = settings.proxyEnabled
        let port = settings.proxyPort
        let proxy = self.proxy
        Task.detached(priority: .userInitiated) {
            let status: ProxyStatus
            if enabled {
                do {
                    try proxy.start(port: port)
                    status = .running(port: port)
                    Log.proxy.info("Proxy listening on loopback port \(port, privacy: .public)")
                } catch {
                    status = .failed(error.localizedDescription)
                    Log.proxy.error("Proxy failed: \(error.localizedDescription, privacy: .public)")
                }
            } else {
                proxy.stop()
                status = .stopped
            }
            await MainActor.run { self.proxyStatus = status }
        }
    }
}
