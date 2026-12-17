import Foundation

/// Compares two profiles key by key. The diff says which keys differ and
/// how, but holds no values: the UI shows values only after reveal.
public struct EnvDiff: Equatable, Sendable {
    public enum Change: Equatable, Sendable {
        case onlyInLeft
        case onlyInRight
        case changed
        case same
    }

    public struct Row: Equatable, Sendable, Identifiable {
        public var id: String { key }
        public let key: String
        public let change: Change
    }

    public let rows: [Row]

    public init(left: [String: SecretValue], right: [String: SecretValue]) {
        let keys = Set(left.keys).union(right.keys).sorted()
        rows = keys.map { key in
            switch (left[key], right[key]) {
            case (.some, .none): return Row(key: key, change: .onlyInLeft)
            case (.none, .some): return Row(key: key, change: .onlyInRight)
            case let (.some(a), .some(b)): return Row(key: key, change: a == b ? .same : .changed)
            case (.none, .none): return Row(key: key, change: .same) // unreachable
            }
        }
    }

    public var differences: [Row] { rows.filter { $0.change != .same } }
    public var isIdentical: Bool { differences.isEmpty }
}
