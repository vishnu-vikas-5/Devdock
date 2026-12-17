import SwiftUI
import DevdockCore

struct MenuContentView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var vault: VaultModel
    @EnvironmentObject private var authenticator: Authenticator

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Group {
                switch model.selectedTab {
                case .ports: PortsView()
                case .vault: VaultView()
                case .databases: DatabasesView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            Divider()
            footer
        }
        .frame(width: 480, height: 560)
        .onDisappear {
            // Closing the menu hides revealed secrets and ends the grace period.
            vault.hideAll()
            authenticator.reset()
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("Devdock").font(.headline)
            Spacer()
            Picker("", selection: $model.selectedTab) {
                ForEach(AppModel.Tab.allCases) { tab in
                    if tab == .vault && model.hasGitWarnings {
                        Label(tab.rawValue, systemImage: "exclamationmark.shield.fill").tag(tab)
                    } else {
                        Text(tab.rawValue).tag(tab)
                    }
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 270)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var footer: some View {
        HStack {
            proxyStatus
            Spacer()
            OpenSettingsButton()
            Button("Quit") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .buttonStyle(.borderless)
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var proxyStatus: some View {
        switch model.proxyStatus {
        case .running(let port):
            Label(port == 80 ? "Proxy on" : "Proxy on :\(port)", systemImage: "circle.fill")
                .foregroundStyle(.green)
                .labelStyle(StatusLabelStyle())
        case .stopped:
            Label("Proxy off", systemImage: "circle")
                .foregroundStyle(.secondary)
                .labelStyle(StatusLabelStyle())
        case .failed(let message):
            Label("Proxy error", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .labelStyle(StatusLabelStyle())
                .help(message)
        }
    }
}

private struct StatusLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 7))
            configuration.title.foregroundStyle(.secondary)
        }
    }
}

/// Opens the Preferences window from a menu bar app on macOS 13 and 14+.
struct OpenSettingsButton: View {
    var body: some View {
        if #available(macOS 14.0, *) {
            SettingsLink { Text("Preferences…") }
                .keyboardShortcut(",")
                .simultaneousGesture(TapGesture().onEnded { NSApp.activate(ignoringOtherApps: true) })
        } else {
            Button("Preferences…") {
                NSApp.activate(ignoringOtherApps: true)
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            }
            .keyboardShortcut(",")
        }
    }
}
