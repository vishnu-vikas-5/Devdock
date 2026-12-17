import SwiftUI
import DevdockCore

@main
struct DevdockApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuContentView()
                .environmentObject(model)
                .environmentObject(model.ports)
                .environmentObject(model.vault)
                .environmentObject(model.databases)
                .environmentObject(model.authenticator)
        } label: {
            Image(nsImage: MenuBarIcon.image(warning: model.hasGitWarnings))
        }
        .menuBarExtraStyle(.window)

        Settings {
            PreferencesView()
                .environmentObject(model)
        }
    }
}
