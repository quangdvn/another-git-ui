import Foundation
import Shell

/// Runs gh read-only, in an environment where no inherited token can override the stored accounts.
public struct GhCLI: Sendable {
    /// Any of these makes gh ignore its stored accounts, so every account would resolve to the same token.
    static let tokenVariables = ["GH_TOKEN", "GITHUB_TOKEN", "GH_ENTERPRISE_TOKEN", "GITHUB_ENTERPRISE_TOKEN", "GH_HOST"]

    public let path: String
    private let runner: any CommandRunner
    private let baseEnvironment: [String: String]

    public init(path: String, runner: any CommandRunner, baseEnvironment: [String: String] = ProcessInfo.processInfo.environment) {
        self.path = path
        self.runner = runner
        self.baseEnvironment = baseEnvironment
    }

    /// The version number from `gh --version`, e.g. "2.106.0".
    public func version() async throws -> String {
        let firstLine = try await run(["--version"]).stdoutText
            .split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let words = firstLine.split(separator: " ")
        if words.count >= 3, words[0] == "gh", words[1] == "version" {
            return String(words[2])
        }
        return firstLine
    }

    /// Every account gh is signed in to, on every host.
    public func accounts() async throws -> [GhAccount] {
        try GhAccount.decodeStatus(try await run(["auth", "status", "--json", "hosts"]).stdout)
    }

    /// `gh auth token -h <host> -u <login>`; works for inactive accounts and refreshes expiring tokens.
    /// The token comes back on stdout only: never pass it to a command line or a log.
    public func token(host: String, login: String) async throws -> String {
        let token = try await run(["auth", "token", "-h", host, "-u", login]).stdoutText
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            throw GHAuthError.commandFailed("gh returned no token for \(login)@\(host)")
        }
        return token
    }

    /// `gh auth switch`, which changes gh's active account for every terminal and agent. The app runs it only when
    /// the user turned it on in Settings ▸ Accounts (CR-04). No token is involved.
    public func switchAccount(host: String, login: String) async throws {
        _ = try await run(["auth", "switch", "--hostname", host, "--user", login])
    }

    func command(_ arguments: [String]) -> Command {
        Command(path, arguments, environment: Self.environment(ghPath: path, base: baseEnvironment), timeout: .seconds(5))
    }

    static func environment(ghPath: String, base: [String: String]) -> [String: String?] {
        let ghDirectory = URL(fileURLWithPath: ghPath).deletingLastPathComponent().path
        // An empty PATH would leave a trailing ":", which means the current directory.
        let inheritedPath = base["PATH"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        var environment: [String: String?] = [
            "PATH": "\(ghDirectory):\(inheritedPath)",
            "GH_PROMPT_DISABLED": "1",
            "GH_NO_UPDATE_NOTIFIER": "1",
            "GH_NO_EXTENSION_UPDATE_NOTIFIER": "1",
            "NO_COLOR": "1",
            "GH_TELEMETRY": "0",
        ]
        for name in tokenVariables {
            environment.updateValue(nil, forKey: name)
        }
        return environment
    }

    private func run(_ arguments: [String]) async throws -> CommandOutput {
        let output: CommandOutput
        do {
            output = try await runner.run(command(arguments))
        } catch let error as ShellError {
            throw GHAuthError.commandFailed(error.localizedDescription)
        }
        guard output.isSuccess else {
            let message = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if message.contains("unknown flag") || message.contains("unknown shorthand flag") {
                throw GHAuthError.ghTooOld
            }
            throw GHAuthError.commandFailed(message.isEmpty ? "gh exited with \(output.termination)" : message)
        }
        return output
    }
}
