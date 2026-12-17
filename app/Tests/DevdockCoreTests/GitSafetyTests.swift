import XCTest
@testable import DevdockCore

final class GitSafetyTests: XCTestCase {
    private var repo: URL!

    override func setUpWithError() throws {
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: GitSafety.gitPath), "git not installed")
        repo = FileManager.default.temporaryDirectory
            .appendingPathComponent("devdock-git-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try git("init", "-q")
        try git("config", "user.email", "test@example.com")
        try git("config", "user.name", "Test")
        try git("config", "commit.gpgsign", "false")
    }

    override func tearDownWithError() throws {
        if let repo { try? FileManager.default.removeItem(at: repo) }
    }

    @discardableResult
    private func git(_ args: String...) throws -> Shell.Result {
        try Shell.run(GitSafety.gitPath, ["-C", repo.path] + args)
    }

    private func write(_ text: String, to name: String) throws {
        try text.write(to: repo.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    func testNotARepository() {
        XCTAssertFalse(GitSafety.check(projectPath: NSTemporaryDirectory()).isGitRepository)
    }

    func testDetectsUnignoredStagedAndTrackedEnv() throws {
        try write("A=placeholder\n", to: ".env")
        XCTAssertEqual(GitSafety.check(projectPath: repo.path).issues, [.envFileNotIgnored])

        try git("add", ".env")
        XCTAssertEqual(Set(GitSafety.check(projectPath: repo.path).issues), [.envFileTracked, .envFileStaged, .envFileNotIgnored])

        try GitSafety.addToGitignore(projectPath: repo.path)
        try git("rm", "-q", "--cached", ".env")
        XCTAssertEqual(GitSafety.check(projectPath: repo.path).issues, [])
    }

    func testHookBlocksEnvFilesAndSecrets() throws {
        XCTAssertEqual(try GitSafety.installHook(projectPath: repo.path), .installed)
        XCTAssertTrue(GitSafety.check(projectPath: repo.path).hookInstalled)
        XCTAssertEqual(try GitSafety.installHook(projectPath: repo.path), .updated)

        try write("hello\n", to: "ok.txt")
        try git("add", "ok.txt")
        XCTAssertTrue(try git("commit", "-qm", "ok").succeeded)

        try write("A=1\n", to: ".env")
        try git("add", "-f", ".env")
        XCTAssertFalse(try git("commit", "-qm", "env").succeeded)
        try git("rm", "-q", "--cached", ".env")

        // Built from parts so this source file doesn't itself look like a key.
        let fakeKey = "AKIA" + String(repeating: "Q", count: 16)
        try write("key = \"\(fakeKey)\"\n", to: "config.py")
        try git("add", "config.py")
        let blocked = try git("commit", "-qm", "secret")
        XCTAssertFalse(blocked.succeeded)
        XCTAssertTrue(blocked.stderr.contains("config.py:1"))
        XCTAssertFalse(blocked.stderr.contains(fakeKey), "the hook must not print the value")
    }

    func testExistingHookIsChained() throws {
        let hooks = repo.appendingPathComponent(".git/hooks")
        try FileManager.default.createDirectory(at: hooks, withIntermediateDirectories: true)
        try "#!/bin/sh\nexit 0\n".write(to: hooks.appendingPathComponent("pre-commit"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try GitSafety.installHook(projectPath: repo.path), .installedAndChainedExisting)
        XCTAssertTrue(FileManager.default.fileExists(atPath: hooks.appendingPathComponent("pre-commit.devdock-chained").path))
    }
}
