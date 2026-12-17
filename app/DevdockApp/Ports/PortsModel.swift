import Foundation
import AppKit
import DevdockCore

/// Scans listening ports on a timer and stops processes on request.
@MainActor
final class PortsModel: ObservableObject {
    @Published private(set) var entries: [PortEntry] = []
    @Published private(set) var lastError: String?
    @Published private(set) var stopping: Set<Int32> = []

    var refreshInterval: TimeInterval {
        didSet { restartTimer() }
    }
    /// Called on the main actor after every successful scan.
    var onScan: (@MainActor ([PortEntry]) -> Void)?

    private let scanner = PortScanner()
    private var timer: Timer?
    private var scanInFlight = false

    init(refreshInterval: TimeInterval) {
        self.refreshInterval = refreshInterval
    }

    func start() {
        refresh()
        restartTimer()
    }

    private func restartTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: refreshInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        t.tolerance = refreshInterval * 0.2
        RunLoop.main.add(t, forMode: .common) // keep ticking while the menu is open
        timer = t
    }

    func refresh() {
        guard !scanInFlight else { return }
        scanInFlight = true
        let scanner = self.scanner
        Task.detached(priority: .utility) {
            let result: Result<[PortEntry], Error> = Result { try scanner.scan() }
            await MainActor.run {
                self.scanInFlight = false
                switch result {
                case .success(let entries):
                    if entries != self.entries { self.entries = entries }
                    self.lastError = nil
                    self.onScan?(entries)
                case .failure(let error):
                    self.lastError = error.localizedDescription
                }
            }
        }
    }

    /// Asks first, then sends SIGTERM and, after 3 seconds, SIGKILL.
    func stop(_ entry: PortEntry) {
        let label = entry.detectedProjectName.map { "\(entry.processName) (\($0))" } ?? entry.processName
        guard Panels.confirm(
            title: "Stop \(label) on port \(entry.port)?",
            message: "Devdock sends SIGTERM to PID \(entry.pid), then SIGKILL if it's still running after 3 seconds. Unsaved work in that process may be lost.",
            confirmTitle: "Stop process",
            destructive: true) else { return }

        let pid = entry.pid
        stopping.insert(pid)
        Task.detached(priority: .userInitiated) {
            let outcome = ProcessKiller.stop(pid: pid)
            await MainActor.run {
                self.stopping.remove(pid)
                switch outcome {
                case .terminated, .killed, .notRunning:
                    Log.ports.info("Stopped PID \(pid, privacy: .public)")
                case .permissionDenied:
                    Panels.showInfo("Couldn't stop \(label)",
                                    "PID \(pid) belongs to another user or to macOS, so Devdock isn't allowed to stop it.")
                case .failed(let code):
                    Panels.showInfo("Couldn't stop \(label)", "kill() failed with error \(code).")
                }
                self.refresh()
            }
        }
    }

    func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func copy(_ url: URL) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(url.absoluteString, forType: .string)
    }
}
