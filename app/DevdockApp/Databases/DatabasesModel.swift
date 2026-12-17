import Foundation
import DevdockCore

/// State for the Databases tab: the SQLite files found in your project
/// folders, grouped by folder. Scans run in the background on request
/// (when the tab opens and from the refresh button), not on a timer.
@MainActor
final class DatabasesModel: ObservableObject {
    @Published private(set) var folders: [DatabaseFolder] = []
    @Published private(set) var roots: [String] = []
    @Published private(set) var truncatedRoots: [String] = []
    @Published private(set) var isScanning = false
    @Published private(set) var lastScan: Date?

    private let scanner = DatabaseScanner()
    private var queuedRoots: [String]?

    var fileCount: Int { folders.reduce(0) { $0 + $1.files.count } }

    func scan(roots: [String]) {
        guard !isScanning else {
            queuedRoots = roots
            return
        }
        isScanning = true
        let scanner = self.scanner
        Task.detached(priority: .utility) {
            let result = scanner.scan(roots: roots)
            await MainActor.run {
                self.isScanning = false
                if result.folders != self.folders { self.folders = result.folders }
                self.roots = result.roots
                self.truncatedRoots = result.truncatedRoots
                self.lastScan = Date()
                Log.databases.info("Found \(result.fileCount, privacy: .public) databases in \(result.roots.count, privacy: .public) folders")
                if let next = self.queuedRoots {
                    self.queuedRoots = nil
                    self.scan(roots: next)
                }
            }
        }
    }
}
