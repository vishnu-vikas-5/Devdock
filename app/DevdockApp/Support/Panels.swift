import AppKit
import UniformTypeIdentifiers

/// Open/save panels and alerts for a menu bar app. The app has no Dock
/// icon, so it must activate itself before showing a window or the panel
/// appears behind other apps.
@MainActor
enum Panels {
    static func activate() {
        NSApp.activate(ignoringOtherApps: true)
    }

    static func chooseFolder(message: String) -> URL? {
        activate()
        let panel = NSOpenPanel()
        panel.message = message
        panel.prompt = "Choose"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func chooseEnvFile(startingIn directory: URL?) -> URL? {
        activate()
        let panel = NSOpenPanel()
        panel.message = "Choose a .env file to import"
        panel.prompt = "Import"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true // .env files are hidden
        panel.directoryURL = directory
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func saveEnvFile(suggestedName: String, in directory: URL?) -> URL? {
        activate()
        let panel = NSSavePanel()
        panel.message = "Export the profile as a dotenv file"
        panel.nameFieldStringValue = suggestedName
        panel.showsHiddenFiles = true
        panel.directoryURL = directory
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// - Returns: true when the user pressed the first (confirm) button.
    static func confirm(title: String, message: String, confirmTitle: String, destructive: Bool = false) -> Bool {
        activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = destructive ? .critical : .warning
        let confirm = alert.addButton(withTitle: confirmTitle)
        if destructive, #available(macOS 11.0, *) { confirm.hasDestructiveAction = true }
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func showError(_ title: String, _ error: Error) {
        activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.runModal()
    }

    static func showInfo(_ title: String, _ message: String) {
        activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.runModal()
    }
}
