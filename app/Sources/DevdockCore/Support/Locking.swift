import Foundation

extension NSLock {
    /// Runs `body` while holding the lock. (`NSLocking.withLock` from the SDK
    /// needs macOS 14; Devdock supports macOS 13.)
    @inline(__always)
    func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
