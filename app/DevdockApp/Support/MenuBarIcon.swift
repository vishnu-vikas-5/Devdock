import AppKit

/// The menu bar icon. Normally a template image (follows light/dark menu
/// bar). With a git safety warning it becomes a red shield; template
/// images ignore color, so that variant is a non-template image.
enum MenuBarIcon {
    static func image(warning: Bool) -> NSImage {
        if warning {
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.white, .systemRed]))
            let image = NSImage(systemSymbolName: "exclamationmark.shield.fill",
                                accessibilityDescription: "Devdock: secrets at risk")?
                .withSymbolConfiguration(config) ?? NSImage()
            image.isTemplate = false
            return image
        }
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        let image = NSImage(systemSymbolName: "server.rack", accessibilityDescription: "Devdock")?
            .withSymbolConfiguration(config) ?? NSImage()
        image.isTemplate = true
        return image
    }
}
