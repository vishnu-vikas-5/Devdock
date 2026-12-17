import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Stops a process politely, then firmly: SIGTERM, wait up to 3 seconds,
/// then SIGKILL if it is still alive.
public enum ProcessKiller {
    public enum Outcome: Equatable, Sendable {
        /// The process exited after SIGTERM.
        case terminated
        /// The process ignored SIGTERM and was killed with SIGKILL.
        case killed
        /// The process was already gone.
        case notRunning
        /// We may not signal it (owned by another user or by the system).
        case permissionDenied
        case failed(errno: Int32)
    }

    public static let gracePeriod: TimeInterval = 3

    /// Blocking for up to `gracePeriod` seconds. Call off the main thread.
    public static func stop(pid: Int32, gracePeriod: TimeInterval = gracePeriod) -> Outcome {
        guard pid > 1 else { return .permissionDenied } // never signal launchd or a group
        if kill(pid, SIGTERM) != 0 {
            return outcome(forErrno: errno)
        }

        let deadline = Date().addingTimeInterval(gracePeriod)
        while Date() < deadline {
            if !isAlive(pid) { return .terminated }
            Thread.sleep(forTimeInterval: 0.1)
        }
        guard isAlive(pid) else { return .terminated }

        if kill(pid, SIGKILL) != 0 {
            let code = errno
            return code == ESRCH ? .terminated : outcome(forErrno: code)
        }
        return .killed
    }

    /// `kill(pid, 0)` checks existence without sending a signal.
    public static func isAlive(_ pid: Int32) -> Bool {
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM // exists, but belongs to someone else
    }

    private static func outcome(forErrno code: Int32) -> Outcome {
        switch code {
        case ESRCH: return .notRunning
        case EPERM: return .permissionDenied
        default: return .failed(errno: code)
        }
    }
}
