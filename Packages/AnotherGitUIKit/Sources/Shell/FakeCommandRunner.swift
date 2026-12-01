import Foundation
import Synchronization

/// A scripted `CommandRunner` for tests: `handler` answers every command, and `commands` records what ran.
public final class FakeCommandRunner: CommandRunner {
    public typealias Handler = @Sendable (Command) async throws -> CommandOutput

    private let handler: Handler
    private let log = Mutex<[Command]>([])

    public init(_ handler: @escaping Handler) {
        self.handler = handler
    }

    public var commands: [Command] {
        log.withLock { $0 }
    }

    public func run(_ command: Command) async throws -> CommandOutput {
        log.withLock { $0.append(command) }
        return try await handler(command)
    }

    public func records(_ command: Command, separator: UInt8) -> AsyncThrowingStream<Data, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let output = try await self.run(command)
                    guard output.isSuccess else {
                        throw ShellError.failed(executable: command.executable, termination: output.termination, stderr: output.stderr)
                    }
                    var splitter = RecordSplitter(separator: separator)
                    for record in splitter.append(output.stdout) {
                        continuation.yield(record)
                    }
                    if let tail = splitter.finish() {
                        continuation.yield(tail)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
