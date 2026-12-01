import Foundation
import Subprocess
import System

/// Runs processes with swift-subprocess. Both pipes are always drained concurrently,
/// so large output can't deadlock; cancellation and timeouts terminate the process.
public struct SubprocessRunner: CommandRunner {
    private static let stderrLimit = 64 * 1024

    public init() {}

    public func run(_ command: Command) async throws -> CommandOutput {
        let (termination, stdout, stderr) = try await Self.withTimeout(command) {
            try await Self.execute(command) { stdout in
                var collected = Data()
                for try await buffer in stdout {
                    guard collected.count + buffer.count <= command.outputLimit else {
                        throw ShellError.outputTooLarge(executable: command.executable, limit: command.outputLimit)
                    }
                    buffer.withUnsafeBytes { collected.append(contentsOf: $0) }
                }
                return collected
            }
        }
        return CommandOutput(termination: termination, stdout: stdout, stderr: stderr)
    }

    public func records(_ command: Command, separator: UInt8) -> AsyncThrowingStream<Data, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (termination, _, stderr) = try await Self.withTimeout(command) {
                        try await Self.execute(command) { stdout in
                            var splitter = RecordSplitter(separator: separator)
                            for try await buffer in stdout {
                                let chunk = buffer.withUnsafeBytes { Data($0) }
                                for record in splitter.append(chunk) {
                                    continuation.yield(record)
                                }
                            }
                            if let tail = splitter.finish() {
                                continuation.yield(tail)
                            }
                        }
                    }
                    guard termination == .exited(0) else {
                        throw ShellError.failed(executable: command.executable, termination: termination, stderr: stderr)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Launches `command`, hands stdout to `consumeStdout` and drains stderr alongside it.
    private static func execute<T: Sendable>(
        _ command: Command,
        consumeStdout: (SubprocessOutputSequence) async throws -> T
    ) async throws -> (CommandOutput.Termination, T, String) {
        var options = PlatformOptions()
        options.teardownSequence = [.gracefulShutDown(allowedDurationToNextStep: .milliseconds(500))]

        let result: ExecutionResult<(T, String), SequenceOutput, SequenceOutput>
        do {
            result = try await Subprocess.run(
                .path(FilePath(command.executable)),
                arguments: Arguments(command.arguments),
                environment: environment(command.environment),
                workingDirectory: command.workingDirectory.map { FilePath($0) },
                platformOptions: options,
                input: .none,
                output: .sequence,
                error: .sequence
            ) { execution in
                async let stderr = drain(execution.standardError)
                do {
                    let value = try await consumeStdout(execution.standardOutput)
                    return (value, try await stderr)
                } catch {
                    // Kill first: the stderr drain only ends once the process closes its pipes.
                    try? execution.send(signal: .kill)
                    _ = try? await stderr
                    throw error
                }
            }
        } catch let error as SubprocessError {
            throw ShellError.launchFailed(executable: command.executable, reason: error.description)
        }
        // Cancellation tears the process down and `run` returns normally, so surface it here.
        try Task.checkCancellation()

        let termination: CommandOutput.Termination = switch result.terminationStatus {
        case .exited(let code): .exited(code)
        case .signaled(let signal): .signaled(signal)
        }
        let (value, stderr) = result.closureResult
        return (termination, value, stderr)
    }

    private static func drain(_ stream: SubprocessOutputSequence) async throws -> String {
        var kept = Data()
        for try await buffer in stream {
            let room = stderrLimit - kept.count
            if room > 0 {
                buffer.withUnsafeBytes { kept.append(contentsOf: $0.prefix(room)) }
            }
        }
        return String(decoding: kept, as: UTF8.self)
    }

    private static func environment(_ overrides: [String: String?]) -> Environment {
        var mapped: [Environment.Key: String?] = [:]
        for (name, value) in overrides {
            if let key = Environment.Key(rawValue: name) {
                mapped[key] = value
            }
        }
        return mapped.isEmpty ? .inherit : .inherit.updating(mapped)
    }

    private static func withTimeout<T: Sendable>(
        _ command: Command,
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        guard let timeout = command.timeout else {
            return try await operation()
        }
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw ShellError.timedOut(executable: command.executable, after: timeout)
            }
            defer { group.cancelAll() }
            guard let value = try await group.next() else {
                throw CancellationError()
            }
            return value
        }
    }
}
