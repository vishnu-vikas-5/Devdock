import os

/// App logging. Messages name actions, ports, keys, files and tables only.
/// Secret values are `SecretValue`s, which print as "<redacted>", and must
/// never be interpolated as `.reveal()`.
enum Log {
    static let ports = Logger(subsystem: "dev.devdock.Devdock", category: "ports")
    static let vault = Logger(subsystem: "dev.devdock.Devdock", category: "vault")
    static let proxy = Logger(subsystem: "dev.devdock.Devdock", category: "proxy")
    /// Databases tab: names files and tables, never cell values.
    static let databases = Logger(subsystem: "dev.devdock.Devdock", category: "databases")
    static let app = Logger(subsystem: "dev.devdock.Devdock", category: "app")
}
