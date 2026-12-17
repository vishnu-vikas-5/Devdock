import XCTest
@testable import DevdockCore

/// These tests use made-up placeholder values, and compare values with
/// XCTAssertTrue so a failure message never contains a value.
final class VaultTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("devdock-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testSecretValueIsRedactedEverywhere() {
        let value = SecretValue("placeholder-value-123")
        XCTAssertEqual("\(value)", "<redacted>")
        XCTAssertEqual(String(describing: value), "<redacted>")
        XCTAssertEqual(String(reflecting: value), "SecretValue(<redacted>)")
        var dumped = ""
        dump(value, to: &dumped)
        XCTAssertFalse(dumped.contains("placeholder"))
        XCTAssertThrowsError(try JSONEncoder().encode([value]))
    }

    func testEnvParsing() {
        let text = """
        # comment
        export PLAIN=abc
        SPACED = with spaces   # trailing comment
        DOUBLE="line1\\nline2 # not a comment"
        SINGLE='raw \\n stays'
        MULTI="first
        second"
        EMPTY=
        bad line
        PLAIN=override
        """
        let result = EnvFile.parse(text)
        let values = Dictionary(uniqueKeysWithValues: result.entries.map { ($0.key, $0.value.reveal()) })
        XCTAssertEqual(result.entries.map(\.key), ["PLAIN", "SPACED", "DOUBLE", "SINGLE", "MULTI", "EMPTY"])
        XCTAssertTrue(values["PLAIN"] == "override")
        XCTAssertTrue(values["SPACED"] == "with spaces")
        XCTAssertTrue(values["DOUBLE"] == "line1\nline2 # not a comment")
        XCTAssertTrue(values["SINGLE"] == "raw \\n stays")
        XCTAssertTrue(values["MULTI"] == "first\nsecond")
        XCTAssertTrue(values["EMPTY"] == "")
        XCTAssertEqual(result.issues.map(\.line), [9])
    }

    func testEnvRoundTrip() {
        let original: [EnvFile.Entry] = [
            .init(key: "A", value: SecretValue("simple")),
            .init(key: "B", value: SecretValue("has space and \"quotes\"")),
            .init(key: "C", value: SecretValue("multi\nline\tand $dollar \\ backslash")),
            .init(key: "D", value: SecretValue("")),
        ]
        let reparsed = EnvFile.parse(EnvFile.serialize(original, header: "header"))
        XCTAssertTrue(reparsed.entries == original)
        XCTAssertTrue(reparsed.issues.isEmpty)
    }

    func testDiff() {
        let diff = EnvDiff(left: ["A": SecretValue("1"), "B": SecretValue("2"), "C": SecretValue("3")],
                           right: ["B": SecretValue("2"), "C": SecretValue("x"), "D": SecretValue("4")])
        XCTAssertEqual(diff.differences.map(\.key), ["A", "C", "D"])
        XCTAssertEqual(diff.differences.map(\.change), [.onlyInLeft, .changed, .onlyInRight])
    }

    func testStoreEncryptsAtRestAndAppliesProfile() throws {
        let project = tempDir.appendingPathComponent("proj", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let paths = AppPaths(directory: tempDir.appendingPathComponent("support"))
        let store = VaultStore(paths: paths, keyProvider: InMemoryKeyProvider())

        let linked = try store.addProject(path: project.path)
        XCTAssertEqual(linked.profiles.map(\.name), ["dev", "staging", "prod"])
        let marker = "placeholder-\(UUID().uuidString)"
        try store.setValue(SecretValue(marker), forKey: "API_TOKEN", projectID: linked.id, profile: "dev")
        try store.setValue(SecretValue("other"), forKey: "API_TOKEN", projectID: linked.id, profile: "prod")

        // The vault file holds the key name but not the value.
        let onDisk = try String(contentsOf: paths.vaultFile, encoding: .utf8)
        XCTAssertTrue(onDisk.contains("API_TOKEN"))
        XCTAssertFalse(onDisk.contains(marker))
        let perms = try FileManager.default.attributesOfItem(atPath: paths.vaultFile.path)[.posixPermissions] as? Int
        XCTAssertEqual(perms, 0o600)

        // Applying writes the plaintext to the project's .env only.
        try store.applyProfile(projectID: linked.id, profile: "dev")
        let env = EnvFile.parse(try String(contentsOf: project.appendingPathComponent(".env"), encoding: .utf8))
        XCTAssertTrue(env.entries.first?.value.reveal() == marker)
        XCTAssertFalse(store.envFileHasUnmanagedContent(projectID: linked.id))
        XCTAssertEqual(store.project(id: linked.id)?.activeProfileName, "dev")

        XCTAssertEqual(try store.diff(projectID: linked.id, left: "dev", right: "prod").differences.map(\.change), [.changed])

        // A new store with the same key reads it back.
        let reopened = VaultStore(paths: paths, keyProvider: InMemoryKeyProvider())
        XCTAssertEqual(reopened.projects.count, 1)
        // ...but a different key cannot decrypt it.
        XCTAssertThrowsError(try reopened.values(projectID: linked.id, profile: "dev"))
    }

    func testImport() throws {
        let project = tempDir.appendingPathComponent("imp", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try "A=1\nB=\"two words\"\n".write(to: project.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        let store = VaultStore(paths: AppPaths(directory: tempDir.appendingPathComponent("s")), keyProvider: InMemoryKeyProvider())
        let linked = try store.addProject(path: project.path)
        XCTAssertTrue(store.envFileHasUnmanagedContent(projectID: linked.id))
        let result = try store.importEnvFile(at: project.appendingPathComponent(".env"), projectID: linked.id, profile: "staging")
        XCTAssertEqual(result.count, 2)
        let values = try store.values(projectID: linked.id, profile: "staging")
        XCTAssertTrue(values["B"]?.reveal() == "two words")
    }
}
