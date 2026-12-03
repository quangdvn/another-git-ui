import Foundation
import os
import Shell

let log = Logger(subsystem: "io.github.quangdvn.AnotherGitUI", category: "GitEngine")

/// Where a repository lives: a worktree (`git -C <path>`), or a bare repository (`git --git-dir=<path>`),
/// since implicit bare-repository discovery can be turned off (`safe.bareRepository=explicit`).
public struct Repository: Sendable, Hashable, Codable {
    public var path: String
    public var isBare: Bool

    public init(path: String, isBare: Bool = false) {
        self.path = path
        self.isBare = isBare
    }

    var locationArguments: [String] {
        isBare ? ["--git-dir=\(path)"] : ["-C", path]
    }

    /// The folder name, without a bare repository's `.git` suffix.
    public var name: String {
        let name = URL(fileURLWithPath: path).lastPathComponent
        return isBare && name.hasSuffix(".git") && name.count > 4 ? String(name.dropLast(4)) : name
    }
}

public enum GitError: Error, Sendable, Equatable, LocalizedError {
    case notInstalled(path: String)
    case notARepository(path: String)
    case failed(command: String, message: String)
    /// The output passed the limit the caller set.
    case tooLarge(command: String)

    public var errorDescription: String? {
        switch self {
        case .notInstalled(let path):
            "Git isn't available at \(path). Install the Command Line Tools with `xcode-select --install`."
        case .notARepository(let path):
            "\(path) isn't a git repository. Choose the folder that contains its .git folder."
        case .failed(let command, let message):
            "git \(command) failed: \(message)"
        case .tooLarge(let command):
            "git \(command) printed more than the app loads at once."
        }
    }
}

/// Runs the git CLI read-only, with machine-readable output: no pager, no prompts and no optional locks,
/// so a refresh never takes `index.lock` while the user works in a terminal or an editor.
public struct Git: Sendable {
    public static let defaultPath = "/usr/bin/git"

    public let path: String
    let runner: any CommandRunner

    public init(path: String = Git.defaultPath, runner: any CommandRunner) {
        self.path = path
        self.runner = runner
    }

    static let environment: [String: String?] = [
        "GIT_OPTIONAL_LOCKS": "0",
        "GIT_TERMINAL_PROMPT": "0",
        "GIT_PAGER": "cat",
        // Inherited overrides would point every command at some other repository.
        "GIT_DIR": nil,
        "GIT_WORK_TREE": nil,
        "GIT_INDEX_FILE": nil,
    ]

    /// `environment` adds to or overrides `Git.environment` for this command only.
    func command(_ arguments: [String], in repository: Repository?, outputLimit: Int? = nil, timeout: Duration? = .seconds(30), environment: [String: String?] = [:]) -> Command {
        let location = repository?.locationArguments ?? []
        // A repository's own config can name commands git runs for fsmonitor, and signature checks run gpg per commit.
        let settings = ["-c", "color.ui=never", "-c", "core.quotepath=off", "-c", "core.fsmonitor=false", "-c", "log.showSignature=false"]
        var command = Command(path, location + settings + arguments, environment: Self.environment.merging(environment) { $1 }, timeout: timeout)
        if let outputLimit {
            command.outputLimit = outputLimit
        }
        return command
    }

    /// Streams the output of `git <arguments>` line by line; ending the iteration stops git.
    func stream(_ arguments: [String], in repository: Repository?, timeout: Duration? = .seconds(30)) -> AsyncThrowingStream<String, any Error> {
        let lines = records(arguments, in: repository, separator: 0x0A, timeout: timeout)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await line in lines {
                        continuation.yield(String(decoding: line, as: UTF8.self))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Streams the output of `git <arguments>` split at `separator`; ending the iteration stops git.
    func records(_ arguments: [String], in repository: Repository?, separator: UInt8, timeout: Duration? = .seconds(30)) -> AsyncThrowingStream<Data, any Error> {
        let records = runner.records(command(arguments, in: repository, timeout: timeout), separator: separator)
        let gitPath = path
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await record in records {
                        continuation.yield(record)
                    }
                    continuation.finish()
                } catch ShellError.launchFailed {
                    continuation.finish(throwing: GitError.notInstalled(path: gitPath))
                } catch let ShellError.failed(_, _, stderr) {
                    continuation.finish(throwing: GitError.failed(command: Self.subcommand(arguments), message: stderr.trimmingCharacters(in: .whitespacesAndNewlines)))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Runs `git <arguments>`; a non-zero exit throws with git's message unless it's in `allowedExits`.
    func run(_ arguments: [String], in repository: Repository?, allowedExits: Set<Int32> = [], outputLimit: Int? = nil, timeout: Duration? = .seconds(30),
             environment: [String: String?] = [:]) async throws -> CommandOutput {
        let output: CommandOutput
        do {
            output = try await runner.run(command(arguments, in: repository, outputLimit: outputLimit, timeout: timeout, environment: environment))
        } catch ShellError.launchFailed {
            throw GitError.notInstalled(path: path)
        } catch ShellError.outputTooLarge {
            throw GitError.tooLarge(command: Self.subcommand(arguments))
        } catch let error as ShellError {
            throw GitError.failed(command: Self.subcommand(arguments), message: error.localizedDescription)
        }
        if case .exited(let code) = output.termination, code == 0 || allowedExits.contains(code) {
            return output
        }
        throw GitError.failed(command: Self.subcommand(arguments), message: output.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The subcommand that `arguments` run, past global options such as `-c <name>=<value>`, for messages.
    static func subcommand(_ arguments: [String]) -> String {
        var index = 0
        while index < arguments.count, arguments[index].hasPrefix("-") {
            index += arguments[index] == "-c" ? 2 : 1
        }
        return index < arguments.count ? arguments[index] : ""
    }

    /// `git version 2.54.0 (Apple Git-157)`.
    public func version() async throws -> String {
        try await run(["version"], in: nil).stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A git command line to show or copy, with each argument quoted for a POSIX shell when it needs it (BF-13).
    public static func commandLine(_ arguments: [String]) -> String {
        (["git"] + arguments).map(shellQuoted).joined(separator: " ")
    }

    /// The argument as it is when no shell treats any of its characters specially, else in single quotes, with each `'`
    /// written as `'\''`.
    public static func shellQuoted(_ argument: String) -> String {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_./=:@%+,")
        if !argument.isEmpty, argument.unicodeScalars.allSatisfy(plain.contains) {
            return argument
        }
        return "'" + argument.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }
}
