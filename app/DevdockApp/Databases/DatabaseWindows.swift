import AppKit
import SwiftUI

/// Opens each database in its own resizable window. One window per file:
/// opening a file that's already open brings its window to the front.
///
/// The windows are plain AppKit windows hosting SwiftUI, rather than a
/// SwiftUI `WindowGroup`, so nothing opens by itself when the menu bar app
/// launches.
@MainActor
enum DatabaseWindows {
    private static var windows: [String: NSWindow] = [:]
    private static var closeObservers: [String: NSObjectProtocol] = [:]

    static func open(_ url: URL) {
        let key = url.standardizedFileURL.path
        Panels.activate()
        if let window = windows[key] {
            window.makeKeyAndOrderFront(nil)
            return
        }

        let controller = NSHostingController(rootView: DatabaseBrowserView(url: url))
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.title = url.lastPathComponent
        window.subtitle = (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 980, height: 640))
        window.center()
        if let frontmost = windows.values.first(where: \.isVisible) {
            window.setFrameTopLeftPoint(window.cascadeTopLeft(from: NSPoint(x: frontmost.frame.minX, y: frontmost.frame.maxY)))
        }

        windows[key] = window
        closeObservers[key] = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { _ in
            Task { @MainActor in
                if let observer = closeObservers.removeValue(forKey: key) {
                    NotificationCenter.default.removeObserver(observer)
                }
                windows[key] = nil
            }
        }
        window.makeKeyAndOrderFront(nil)
    }
}
