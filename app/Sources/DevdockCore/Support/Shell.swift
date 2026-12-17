import Foundation

/// Runs command-line tools (lsof, ps, git) without a shell, so arguments are
/// never interpreted, and with a timeout so a stuck tool cannot hang the UI.
public enum Shell {
    public struct Result: Sendable {
        public let status: Int32
        public let stdout: String
        public let stderr: String
        public var succeeded: Bool { status == 0 }
    }

    public enum Failure: Error, Sendable {
        case launchFailed(String)
        case timedOut(String)
    }

    /// Runs `executable` with `arguments` and returns its output.
    /// - Parameters:
    ///   - currentDirectory: working directory for the child process.
    ///   - timeout: seconds before the child is terminated.
    public static func run(_ executable: String,
                           _ arguments: [String],
                           currentDirectory: URL? = nil,
                           timeout: TimeInterval = 10) throws -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let currentDirectory { process.currentDirectoryURL = currentDirectory }

        // Keep a predictable, non-localised environment for parsing.
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = "C"
        env["GIT_TERMINAL_PROMPT"] = "0"
        process.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice

        // Drain both pipes concurrently so a chatty child cannot block on a
        // full pipe buffer while we wait for it to exit.
        let group = DispatchGroup()
        let outBox = DataBox()
        let errBox = DataBox()
        let outReader = outPipe.fileHandleForReading
        let errReader = errPipe.fileHandleForReading
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            outBox.data = outReader.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            errBox.data = errReader.readDataToEndOfFile()
            group.leave()
        }

        do {
            try process.run()
        } catch {
            // Close our ends so the reader threads finish.
            try? outPipe.fileHandleForWriting.close()
            try? errPipe.fileHandleForWriting.close()
            group.wait()
            throw Failure.launchFailed("\(executable): \(error.localizedDescription)")
        }

        let deadline = DispatchTime.now() + timeout
        if group.wait(timeout: deadline) == .timedOut {
            process.terminate()
            _ = group.wait(timeout: .now() + 1)
            throw Failure.timedOut(executable)
        }
        process.waitUntilExit()

        return Result(status: process.terminationStatus,
                      stdout: String(decoding: outBox.data, as: UTF8.self),
                      stderr: String(decoding: errBox.data, as: UTF8.self))
    }
}

/// Written by one reader thread, read only after the DispatchGroup is done.
private final class DataBox: @unchecked Sendable {
    var data = Data()
}
