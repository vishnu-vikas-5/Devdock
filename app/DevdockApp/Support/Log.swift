import os

/// App logging. Messages name actions, ports, keys and files only.
/// Secret values are `SecretValue`s, which print as "<redacted>", and must
/// never be interpolated as `.reveal()`.
enum Log {
    static let ports = Logger(subsystem: "dev.devdock.Devdock", category: "ports")
    static let vault = Logger(subsystem: "dev.devdock.Devdock", category: "vault")
    static let proxy = Logger(subsystem: "dev.devdock.Devdock", category: "proxy")
    static let app = Logger(subsystem: "dev.devdock.Devdock", category: "app")
}
