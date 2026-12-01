import Foundation

/// A process to launch. `executable` is an absolute path; nothing is looked up on `PATH`.
public struct Command: Sendable, Hashable {
    public var executable: String
    public var arguments: [String]
    /// Overrides applied on top of the app's environment. A `nil` value removes the variable.
    public var environment: [String: String?]
    public var workingDirectory: String?
    public var timeout: Duration?
    /// Maximum stdout bytes `run` collects before failing with `ShellError.outputTooLarge`.
    public var outputLimit: Int

    public init(
        _ executable: String,
        _ arguments: [String] = [],
        environment: [String: String?] = [:],
        workingDirectory: String? = nil,
        timeout: Duration? = .seconds(30),
        outputLimit: Int = 64 * 1024 * 1024
    ) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.workingDirectory = workingDirectory
        self.timeout = timeout
        self.outputLimit = outputLimit
    }
}

public struct CommandOutput: Sendable, Equatable {
    public enum Termination: Sendable, Equatable {
        case exited(Int32)
        case signaled(Int32)
    }

    public var termination: Termination
    public var stdout: Data
    public var stderr: String

    public init(termination: Termination, stdout: Data = Data(), stderr: String = "") {
        self.termination = termination
        self.stdout = stdout
        self.stderr = stderr
    }

    public static func exited(_ code: Int32, stdout: String = "", stderr: String = "") -> CommandOutput {
        CommandOutput(termination: .exited(code), stdout: Data(stdout.utf8), stderr: stderr)
    }

    public var isSuccess: Bool { termination == .exited(0) }
    public var stdoutText: String { String(decoding: stdout, as: UTF8.self) }
}

public enum ShellError: Error, Sendable, Equatable, LocalizedError {
    case launchFailed(executable: String, reason: String)
    case timedOut(executable: String, after: Duration)
    case outputTooLarge(executable: String, limit: Int)
    /// A streamed command exited unsuccessfully. `run` reports this as a normal result instead.
    case failed(executable: String, termination: CommandOutput.Termination, stderr: String)

    public var errorDescription: String? {
        switch self {
        case .launchFailed(let executable, let reason):
            "Couldn't start \(Self.name(executable)): \(reason)"
        case .timedOut(let executable, let after):
            "\(Self.name(executable)) didn't finish within \(after.formatted(.units(allowed: [.seconds, .milliseconds])))."
        case .outputTooLarge(let executable, let limit):
            "\(Self.name(executable)) produced more than \(limit.formatted(.byteCount(style: .file))) of output."
        case .failed(let executable, let termination, let stderr):
            "\(Self.name(executable)) failed (\(termination)): \(stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
        }
    }

    private static func name(_ executable: String) -> String {
        URL(fileURLWithPath: executable).lastPathComponent
    }
}

/// Launches processes. Inject `SubprocessRunner` in the app and `FakeCommandRunner` in tests.
public protocol CommandRunner: Sendable {
    /// Runs to completion, collecting stdout (up to `outputLimit`) and the start of stderr.
    /// A non-zero exit is a normal result; inspect `CommandOutput.termination`.
    func run(_ command: Command) async throws -> CommandOutput

    /// Streams stdout as records split on `separator` (e.g. `0` for `git … -z`, `0x0A` for lines).
    /// The stream finishes with `ShellError.failed` if the process exits unsuccessfully.
    /// Ending the iteration early terminates the process.
    func records(_ command: Command, separator: UInt8) -> AsyncThrowingStream<Data, any Error>
}
