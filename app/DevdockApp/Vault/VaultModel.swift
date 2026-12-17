import Foundation
import DevdockCore

/// State for the Vault tab: linked projects, their profiles, revealed
/// values and git safety reports.
///
/// Values are decrypted only when they're needed: to write the project's
/// env file, to export, to compare profiles, or after the user authenticates
/// to reveal one. Revealed values are kept in memory for a short time and
/// dropped when the menu closes.
@MainActor
final class VaultModel: ObservableObject {
    @Published private(set) var projects: [VaultProject] = []
    @Published var selectedProjectID: UUID?
    @Published var selectedProfile: String = "dev"
    @Published private(set) var revealed: [String: SecretValue] = [:]
    @Published private(set) var gitReports: [UUID: GitSafetyReport] = [:]
    @Published var errorMessage: String?

    static let revealDuration: TimeInterval = 30

    let store: VaultStore
    private var gitTimer: Timer?
    private var hideTask: Task<Void, Never>?

    init(store: VaultStore) {
        self.store = store
        reload()
        selectedProjectID = projects.first?.id
        if let first = projects.first {
            selectedProfile = first.activeProfileName ?? first.profiles.first?.name ?? "dev"
        }
    }

    // MARK: Derived state

    var selectedProject: VaultProject? {
        guard let id = selectedProjectID else { return nil }
        return projects.first { $0.id == id }
    }

    var currentProfile: VaultProfile? {
        selectedProject?.profile(named: selectedProfile)
    }

    /// True when any linked project's env file is committed, staged or not
    /// ignored. Drives the red menu bar icon.
    var hasGitWarnings: Bool {
        gitReports.values.contains { $0.hasWarnings }
    }

    func reload() {
        projects = store.projects
        if let id = selectedProjectID, !projects.contains(where: { $0.id == id }) {
            selectedProjectID = projects.first?.id
        }
        if let project = selectedProject, project.profile(named: selectedProfile) == nil {
            selectedProfile = project.profiles.first?.name ?? "dev"
        }
    }

    func select(projectID: UUID) {
        selectedProjectID = projectID
        hideAll()
        if let project = selectedProject {
            selectedProfile = project.activeProfileName ?? project.profiles.first?.name ?? "dev"
        }
    }

    func select(profile: String) {
        selectedProfile = profile
        hideAll()
    }

    // MARK: Git safety

    func startMonitoring() {
        refreshGitReports()
        gitTimer?.invalidate()
        let t = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshGitReports() }
        }
        RunLoop.main.add(t, forMode: .common)
        gitTimer = t
    }

    func refreshGitReports() {
        let targets = projects.map { ($0.id, $0.path, $0.envFileName) }
        Task.detached(priority: .utility) {
            var reports: [UUID: GitSafetyReport] = [:]
            for (id, path, envFile) in targets {
                reports[id] = GitSafety.check(projectPath: path, envFileName: envFile)
            }
            await MainActor.run {
                if reports != self.gitReports { self.gitReports = reports }
            }
        }
    }

    func installHook(for project: VaultProject) {
        do {
            let result = try GitSafety.installHook(projectPath: project.path)
            switch result {
            case .installed:
                Panels.showInfo("Pre-commit hook installed",
                                "Commits in \(project.name) are now checked for env files and secret-looking lines.")
            case .updated:
                Panels.showInfo("Pre-commit hook updated", "\(project.name) has the latest Devdock hook.")
            case .installedAndChainedExisting:
                Panels.showInfo("Pre-commit hook installed",
                                "\(project.name) already had a pre-commit hook. It was kept and now runs before Devdock's checks.")
            }
        } catch {
            Panels.showError("Couldn't install the hook", error)
        }
        refreshGitReports()
    }

    func addToGitignore(for project: VaultProject) {
        do {
            try GitSafety.addToGitignore(projectPath: project.path, envFileName: project.envFileName)
        } catch {
            Panels.showError("Couldn't update .gitignore", error)
        }
        refreshGitReports()
    }

    // MARK: Projects and profiles

    func linkProject() {
        guard let folder = Panels.chooseFolder(message: "Choose a project folder to link to the vault") else { return }
        do {
            let project = try store.addProject(path: folder.path)
            reload()
            select(projectID: project.id)
            // Offer to bring in the project's existing .env.
            if FileManager.default.fileExists(atPath: project.envFileURL.path),
               Panels.confirm(title: "Import \(project.envFileName)?",
                              message: "\(project.name) already has \(project.envFileName). Import it into the \(selectedProfile) profile? Values are encrypted in the vault.",
                              confirmTitle: "Import") {
                importEnv(from: project.envFileURL)
            }
            refreshGitReports()
        } catch {
            Panels.showError("Couldn't link the project", error)
        }
    }

    func unlink(_ project: VaultProject) {
        guard Panels.confirm(title: "Remove \(project.name) from the vault?",
                             message: "Its encrypted profiles are deleted from Devdock. The project's own \(project.envFileName) is left as it is.",
                             confirmTitle: "Remove", destructive: true) else { return }
        perform("Couldn't remove the project") { try store.removeProject(id: project.id) }
    }

    func addProfile(named name: String) {
        guard let id = selectedProjectID else { return }
        perform("Couldn't add the profile") {
            try store.addProfile(projectID: id, name: name)
        }
        selectedProfile = name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func deleteProfile(_ name: String) {
        guard let id = selectedProjectID else { return }
        guard Panels.confirm(title: "Delete the \(name) profile?",
                             message: "All of its variables are deleted from the vault.",
                             confirmTitle: "Delete", destructive: true) else { return }
        perform("Couldn't delete the profile") { try store.removeProfile(projectID: id, name: name) }
    }

    /// Writes the selected profile to the project's env file.
    func applySelectedProfile() {
        guard let project = selectedProject else { return }
        let profile = selectedProfile
        if store.envFileHasUnmanagedContent(projectID: project.id) {
            guard Panels.confirm(
                title: "Replace \(project.envFileName)?",
                message: "\(project.envFileName) in \(project.name) wasn't written by Devdock. Switching to \(profile) replaces its contents. Import it first if you want to keep it.",
                confirmTitle: "Replace") else { return }
        }
        perform("Couldn't write \(project.envFileName)") {
            try store.applyProfile(projectID: project.id, profile: profile)
        }
        Log.vault.info("Applied a profile to a project env file")
        refreshGitReports()
    }

    // MARK: Variables

    func setValue(_ value: String, forKey key: String) {
        guard let id = selectedProjectID else { return }
        let trimmedKey = key.trimmingCharacters(in: .whitespaces)
        perform("Couldn't save \(trimmedKey)") {
            try store.setValue(SecretValue(value), forKey: trimmedKey, projectID: id, profile: selectedProfile)
        }
        revealed[trimmedKey] = nil
    }

    func deleteKey(_ key: String) {
        guard let id = selectedProjectID else { return }
        perform("Couldn't delete \(key)") {
            try store.removeKey(key, projectID: id, profile: selectedProfile)
        }
        revealed[key] = nil
    }

    func importEnv(from url: URL? = nil) {
        guard let project = selectedProject else { return }
        let source = url ?? Panels.chooseEnvFile(startingIn: URL(fileURLWithPath: project.path, isDirectory: true))
        guard let source else { return }
        do {
            let result = try store.importEnvFile(at: source, projectID: project.id, profile: selectedProfile)
            reload()
            var message = "Imported \(result.count) variables into \(selectedProfile)."
            if !result.issues.isEmpty {
                let lines = result.issues.map { "line \($0.line): \($0.reason)" }.joined(separator: "\n")
                message += "\n\nSkipped:\n\(lines)"
            }
            Panels.showInfo("Import finished", message)
        } catch {
            Panels.showError("Couldn't import the file", error)
        }
    }

    /// Exporting writes plaintext, so it needs authentication first.
    func exportSelectedProfile(authenticator: Authenticator) async {
        guard let project = selectedProject else { return }
        let profile = selectedProfile
        guard await authenticator.authenticate(reason: "export the \(profile) profile of \(project.name)") else { return }
        guard let url = Panels.saveEnvFile(suggestedName: ".env.\(profile)",
                                           in: URL(fileURLWithPath: project.path, isDirectory: true)) else { return }
        perform("Couldn't export") {
            try store.exportProfile(projectID: project.id, profile: profile, to: url)
        }
    }

    // MARK: Reveal

    func isRevealed(_ key: String) -> Bool { revealed[key] != nil }

    func reveal(_ key: String, authenticator: Authenticator) async {
        guard let project = selectedProject else { return }
        guard await authenticator.authenticate(reason: "reveal \(key) in \(project.name)") else { return }
        do {
            if let value = try store.value(projectID: project.id, profile: selectedProfile, key: key) {
                revealed[key] = value
                scheduleHide()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func hide(_ key: String) {
        revealed[key] = nil
    }

    func hideAll() {
        hideTask?.cancel()
        if !revealed.isEmpty { revealed = [:] }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.revealDuration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.hideAll()
        }
    }

    // MARK: Diff

    func diff(left: String, right: String) -> EnvDiff? {
        guard let id = selectedProjectID else { return nil }
        do {
            return try store.diff(projectID: id, left: left, right: right)
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    // MARK: Helpers

    private func perform(_ failureTitle: String, _ action: () throws -> Void) {
        do {
            try action()
            errorMessage = nil
        } catch {
            errorMessage = "\(failureTitle): \(error.localizedDescription)"
        }
        reload()
    }
}
