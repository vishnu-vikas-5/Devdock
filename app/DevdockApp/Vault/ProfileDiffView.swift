import SwiftUI
import DevdockCore

/// Compares two profiles by key. Shows which keys are missing or have a
/// different value, never the values themselves.
struct ProfileDiffView: View {
    let project: VaultProject
    @EnvironmentObject private var vault: VaultModel

    @State private var left = ""
    @State private var right = ""
    @State private var diff: EnvDiff?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                picker(selection: $left)
                Image(systemName: "arrow.left.and.right").foregroundStyle(.secondary)
                picker(selection: $right)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            Divider()

            if let diff {
                if diff.isIdentical {
                    Text("\(left) and \(right) have the same keys and values.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(diff.differences) { row in
                                HStack {
                                    Text(row.key)
                                        .font(.system(.callout, design: .monospaced))
                                    Spacer()
                                    Text(describe(row.change))
                                        .font(.caption)
                                        .foregroundStyle(color(row.change))
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                Divider().padding(.leading, 14)
                            }
                        }
                    }
                }
            }
        }
        .onAppear(perform: pickDefaults)
        .onChange(of: project.id) { _ in pickDefaults() }
        .onChange(of: left) { _ in recompute() }
        .onChange(of: right) { _ in recompute() }
    }

    private func picker(selection: Binding<String>) -> some View {
        Picker("", selection: selection) {
            ForEach(project.profiles) { Text($0.name).tag($0.name) }
        }
        .labelsHidden()
    }

    private func pickDefaults() {
        let names = project.profiles.map(\.name)
        left = names.contains(vault.selectedProfile) ? vault.selectedProfile : (names.first ?? "")
        right = names.first(where: { $0 != left }) ?? left
        recompute()
    }

    /// Decrypts both profiles in memory to compare them; only the result
    /// (key + kind of change) is kept.
    private func recompute() {
        diff = vault.diff(left: left, right: right)
    }

    private func describe(_ change: EnvDiff.Change) -> String {
        switch change {
        case .onlyInLeft: return "only in \(left)"
        case .onlyInRight: return "only in \(right)"
        case .changed: return "different value"
        case .same: return "same"
        }
    }

    private func color(_ change: EnvDiff.Change) -> Color {
        switch change {
        case .onlyInLeft, .onlyInRight: return .orange
        case .changed: return .blue
        case .same: return .secondary
        }
    }
}
