import Foundation
import LocalAuthentication

/// Asks for Touch ID, or the Mac's login password when Touch ID isn't
/// available, before secrets are revealed or exported. A successful check
/// is trusted for a short grace period so revealing several values doesn't
/// prompt every time.
@MainActor
final class Authenticator: ObservableObject {
    static let gracePeriod: TimeInterval = 60

    private var lastSuccess: Date?

    var isWithinGracePeriod: Bool {
        guard let lastSuccess else { return false }
        return Date().timeIntervalSince(lastSuccess) < Self.gracePeriod
    }

    /// - Returns: true when the user proved who they are.
    func authenticate(reason: String) async -> Bool {
        if isWithinGracePeriod { return true }
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        var error: NSError?
        // .deviceOwnerAuthentication = Touch ID with password fallback.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            Log.vault.error("Authentication unavailable: \(error?.localizedDescription ?? "unknown", privacy: .public)")
            return false
        }
        do {
            let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            if ok { lastSuccess = Date() }
            return ok
        } catch {
            return false
        }
    }

    /// Forget the grace period, e.g. when the menu closes.
    func reset() {
        lastSuccess = nil
    }
}
