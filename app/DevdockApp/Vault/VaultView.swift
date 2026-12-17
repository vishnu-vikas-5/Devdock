import SwiftUI
import DevdockCore

struct VaultView: View {
    @EnvironmentObject private var vault: VaultModel
    @EnvironmentObject private var authenticator: Authenticator

    @State private var showingDiff = false
    @State private var newProfileName = ""
    @State private var addingProfile = false

    var body: some View {
        VStack(spacing: 0) {
            projectBar
            Divider()
            if let project = vault.selectedProject {
                if let report = vault.gitReports[project.id], report.isGitRepository,
                   report.hasWarnings || !report.hookInstalled {
                    GitSafetyBanner(project: project, report: report)
                    Divider()
                }
                profileBar(project)
                Divider()
                if showingDiff {
                    ProfileDiffView(project: project)
                } else {
                    VariablesList()
                }
                if let message = vault.errorMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .padding(8)
                }
            } else {
                emptyState
            }
        }
    }

    // MARK: Project bar

    private var projectBar: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(vault.projects) { project in
                    Button {
                        vault.select(projectID: project.id)
                        showingDiff = false
                    } label: {
                        if vault.gitReports[project.id]?.hasWarnings == true {
                            Label(project.name, systemImage: "exclamationmark.shield.fill")
                        } else {
                            Text(project.name)
                        }
                    }
                }
                if !vault.projects.isEmpty { Divider() }
                Button("Link a project folder…") { vault.linkProject() }
                if let project = vault.selectedProject {
                    Button("Remove \(project.name) from vault…", role: .destructive) { vault.unlink(project) }
                }
            } label: {
                Label(vault.selectedProject?.name ?? "No project", systemImage: "folder")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Spacer()

            if let project = vault.selectedProject {
                Text((project.path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: Profile bar

    private func profileBar(_ project: VaultProject) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Picker("Profile", selection: Binding(
                    get: { vault.selectedProfile },
                    set: { vault.select(profile: $0) })) {
                    ForEach(project.profiles) { profile in
                        Text(profile.name).tag(profile.name)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Menu {
                    Button("New profile…") { addingProfile = true }
                    Button("Delete \(vault.selectedProfile)…", role: .destructive) {
                        vault.deleteProfile(vault.selectedProfile)
                    }
                    .disabled(project.profiles.count <= 1)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            if addingProfile {
                HStack {
                    TextField("Profile name, e.g. preview", text: $newProfileName)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addProfile)
                    Button("Add", action: addProfile)
                    Button("Cancel") { addingProfile = false; newProfileName = "" }
                }
                .controlSize(.small)
            }

            HStack(spacing: 8) {
                let isActive = project.activeProfileName == vault.selectedProfile
                Button {
                    vault.applySelectedProfile()
                } label: {
                    Label(isActive ? "Rewrite \(project.envFileName)" : "Switch to \(vault.selectedProfile)",
                          systemImage: "arrow.triangle.2.circlepath")
                }
                .help("Write the \(vault.selectedProfile) values to \(project.envFileName)")
                if isActive {
                    Text("active").font(.caption).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.green.opacity(0.2)))
                }
                Spacer()
                Button("Import…") { vault.importEnv() }
                Button("Export…") {
                    Task { await vault.exportSelectedProfile(authenticator: authenticator) }
                }
                Toggle(isOn: $showingDiff) { Text("Diff") }
                    .toggleStyle(.button)
                    .disabled(project.profiles.count < 2)
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func addProfile() {
        let name = newProfileName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        vault.addProfile(named: name)
        newProfileName = ""
        addingProfile = false
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "lock.shield").font(.largeTitle).foregroundStyle(.secondary)
            Text("Keep each project's .env in encrypted profiles.")
                .foregroundStyle(.secondary)
            Button("Link a project folder…") { vault.linkProject() }
                .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Variables

private struct VariablesList: View {
    @EnvironmentObject private var vault: VaultModel
    @EnvironmentObject private var authenticator: Authenticator

    @State private var newKey = ""
    @State private var newValue = ""
    @State private var editingKey: String?

    var body: some View {
        VStack(spacing: 0) {
            if let profile = vault.currentProfile, !profile.entries.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(profile.entries) { entry in
                            row(entry.key)
                            Divider().padding(.leading, 14)
                        }
                    }
                }
            } else {
                Text("No variables in \(vault.selectedProfile) yet. Add one below or import a .env file.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            addForm
        }
    }

    private func row(_ key: String) -> some View {
        HStack(spacing: 8) {
            Text(key)
                .font(.system(.callout, design: .monospaced).weight(.medium))
                .lineLimit(1)
                .frame(width: 170, alignment: .leading)
                .help(key)

            if let value = vault.revealed[key] {
                Text(value.reveal())
                    .font(.system(.callout, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            } else {
                Text(SecretValue.mask)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)

            Button {
                if vault.isRevealed(key) {
                    vault.hide(key)
                } else {
                    Task { await vault.reveal(key, authenticator: authenticator) }
                }
            } label: {
                Image(systemName: vault.isRevealed(key) ? "eye.slash" : "eye")
            }
            .buttonStyle(.borderless)
            .help(vault.isRevealed(key) ? "Hide" : "Reveal (Touch ID or password)")

            Menu {
                Button("Replace value…") {
                    editingKey = key
                    newKey = key
                    newValue = ""
                }
                Button("Delete \(key)", role: .destructive) { vault.deleteKey(key) }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    private var addForm: some View {
        HStack(spacing: 6) {
            TextField("KEY", text: $newKey)
                .textFieldStyle(.roundedBorder)
                .font(.system(.callout, design: .monospaced))
                .frame(width: 150)
                .disabled(editingKey != nil)
            // SecureField: a value typed here is never shown on screen.
            SecureField(editingKey == nil ? "value" : "new value", text: $newValue)
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
            Button(editingKey == nil ? "Add" : "Save", action: save)
                .disabled(!EnvFile.isValidKey(newKey.trimmingCharacters(in: .whitespaces)))
            if editingKey != nil {
                Button("Cancel") { clearForm() }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func save() {
        let key = newKey.trimmingCharacters(in: .whitespaces)
        guard EnvFile.isValidKey(key) else { return }
        vault.setValue(newValue, forKey: key)
        clearForm()
    }

    private func clearForm() {
        newKey = ""
        newValue = ""
        editingKey = nil
    }
}

// MARK: - Git safety

private struct GitSafetyBanner: View {
    let project: VaultProject
    let report: GitSafetyReport
    @EnvironmentObject private var vault: VaultModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(report.issues, id: \.self) { issue in
                Label(issue.message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.caption)
            }
            HStack {
                if report.issues.contains(.envFileNotIgnored) {
                    Button("Add \(project.envFileName) to .gitignore") { vault.addToGitignore(for: project) }
                }
                if !report.hookInstalled {
                    Button("Install pre-commit hook") { vault.installHook(for: project) }
                        .help("Blocks commits that add env files or secret-looking lines such as AWS keys")
                }
            }
            .controlSize(.small)
            if report.issues.isEmpty && !report.hookInstalled {
                Text("No problems found. A pre-commit hook would stop secrets from being committed by accident.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(report.hasWarnings ? Color.red.opacity(0.08) : Color.clear)
    }
}
