import Foundation
import Shell

/// What git reports about a repository.
public struct RepositoryInfo: Sendable, Equatable {
    public enum Head: Sendable, Equatable {
        case branch(String)
        /// A branch with no commits yet.
        case unborn(String)
        case detached(String)
    }

    /// The top level of the worktree, or the git directory of a bare repository.
    public var repository: Repository
    /// `sha1` or `sha256`.
    public var objectFormat: String
    public var head: Head
    public var remotes: [Remote]

    public init(repository: Repository, objectFormat: String, head: Head, remotes: [Remote]) {
        self.repository = repository
        self.objectFormat = objectFormat
        self.head = head
        self.remotes = remotes
    }

    /// The GitHub repository behind `origin`, or else behind the first remote that has one.
    public var gitHub: GitHubRepository? {
        remotes.first { $0.name == "origin" }?.gitHub ?? remotes.lazy.compactMap(\.gitHub).first
    }

    /// The name of the remote behind `gitHub`.
    public var gitHubRemote: String? {
        gitHub.flatMap { gitHub in remotes.first { $0.gitHub == gitHub }?.name }
    }
}

/// A remote's name and the repository it points at. The URL itself isn't kept: it can carry credentials.
public struct Remote: Sendable, Equatable {
    public var name: String
    public var gitHub: GitHubRepository?
    /// For an SSH remote: the private key paths ssh would try for its host, in order (`ssh -G`). Only paths.
    public var identityFiles: [String]
    /// For `https://<login>@host/…`: the login, when it looks like one (a token in that place is dropped).
    public var httpsUser: String?

    public init(name: String, gitHub: GitHubRepository?, identityFiles: [String] = [], httpsUser: String? = nil) {
        self.name = name
        self.gitHub = gitHub
        self.identityFiles = identityFiles
        self.httpsUser = httpsUser
    }
}

/// `owner/name` on a host.
public struct GitHubRepository: Sendable, Hashable, Codable {
    public var host: String
    public var owner: String
    public var name: String

    public init(host: String, owner: String, name: String) {
        self.host = host
        self.owner = owner
        self.name = name
    }

    public var fullName: String { "\(owner)/\(name)" }

    /// GitHub's page for opening a pull request from `head` into `base` (CR-13). Branch names keep their slashes;
    /// characters a URL path can't hold, such as `#`, `%` or non-ASCII letters, are escaped.
    public func compareURL(base: String, head: String) -> URL? {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "%#?;")
        guard let base = base.addingPercentEncoding(withAllowedCharacters: allowed),
              let head = head.addingPercentEncoding(withAllowedCharacters: allowed)
        else {
            return nil
        }
        return URL(string: "https://\(host)/\(owner)/\(name)/compare/\(base)...\(head)?expand=1")
    }

    /// Parses `[user@]host:owner/name.git`, `ssh://[user@]host[:port]/owner/name.git`, `https://host/owner/name` and `git://`.
    /// `isSSH` says the host may be an alias from `~/.ssh/config`. Local paths give nil.
    static func parse(_ url: String) -> (repository: GitHubRepository, isSSH: Bool)? {
        parseRemote(url).map { ($0.repository, $0.isSSH) }
    }

    /// Also returns an HTTPS URL's user when it looks like a GitHub login rather than a token or `user:password`.
    static func parseRemote(_ url: String) -> (repository: GitHubRepository, isSSH: Bool, httpsUser: String?)? {
        var authority: Substring
        let path: Substring
        let isSSH: Bool
        var user: String?
        if let scheme = url.range(of: "://") {
            let kind = url[..<scheme.lowerBound].lowercased()
            guard ["https", "http", "ssh", "git", "git+ssh", "ssh+git"].contains(kind) else { return nil }
            let rest = url[scheme.upperBound...]
            guard let slash = rest.firstIndex(of: "/") else { return nil }
            authority = rest[..<slash]
            path = rest[rest.index(after: slash)...]
            isSSH = kind.contains("ssh")
            if let colon = authority.lastIndex(of: ":"), !authority[colon...].contains("@") {
                authority = authority[..<colon]
            }
            if kind.hasPrefix("http"), let at = authority.lastIndex(of: "@") {
                user = Self.login(authority[..<at])
            }
        } else if let colon = url.firstIndex(of: ":"), !url[..<colon].contains("/") {
            authority = url[..<colon]
            path = url[url.index(after: colon)...]
            isSSH = true
        } else {
            return nil
        }
        if let at = authority.lastIndex(of: "@") {
            authority = authority[authority.index(after: at)...]
        }
        let parts = path.split(separator: "/")
        guard !authority.isEmpty, parts.count >= 2 else { return nil }
        var name = String(parts[parts.count - 1])
        if name.hasSuffix(".git") {
            name.removeLast(4)
        }
        let owner = String(parts[parts.count - 2])
        guard !owner.isEmpty, !name.isEmpty else { return nil }
        return (GitHubRepository(host: authority.lowercased(), owner: owner, name: name), isSSH, user)
    }

    /// `octo`, `octo-cat` or an enterprise-managed `octo_acme`; nil for tokens (`ghp_…`, `github_pat_…`, long
    /// strings) and for `user:password`.
    static func login(_ text: Substring) -> String? {
        guard !text.contains(":"), (1...39).contains(text.count), !text.hasPrefix("github_pat_"),
              !["ghp_", "gho_", "ghu_", "ghs_", "ghr_"].contains(where: text.hasPrefix) else { return nil }
        let parts = text.split(separator: "_", omittingEmptySubsequences: false)
        guard parts.count <= 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } }),
              text.first?.isLetter == true || text.first?.isNumber == true else { return nil }
        return String(text)
    }
}

extension Git {
    /// Validates the repository at or above `url` and describes it. A folder that only works as a bare repository
    /// is opened with `--git-dir`, since implicit bare-repository discovery may be turned off.
    public func inspect(_ url: URL) async throws -> RepositoryInfo {
        let path = url.standardizedFileURL.path
        let flags = ["--is-bare-repository", "--show-object-format", "--absolute-git-dir"]
        let repository: Repository
        let format: String
        // One process for the common case, a worktree; `--show-toplevel` fails in a bare repository.
        if let worktree = try await attempt(flags + ["--show-toplevel"], in: Repository(path: path)), worktree[0] == "false" {
            repository = Repository(path: worktree[3])
            format = worktree[1]
        } else if let bare = try await attempt(flags, in: Repository(path: path)), bare[0] == "true" {
            repository = Repository(path: bare[2], isBare: true)
            format = bare[1]
        } else if let bare = try await attempt(flags, in: Repository(path: path, isBare: true)), bare[0] == "true" {
            repository = Repository(path: bare[2], isBare: true)
            format = bare[1]
        } else {
            throw GitError.notARepository(path: path)
        }
        async let head = head(repository)
        async let remotes = remotes(repository)
        return RepositoryInfo(repository: repository, objectFormat: format, head: try await head, remotes: try await remotes)
    }

    /// `rev-parse` output, or nil when git says this isn't a repository this way.
    private func attempt(_ flags: [String], in repository: Repository) async throws -> [String]? {
        do {
            return try await revParse(flags, in: repository)
        } catch GitError.failed {
            return nil
        }
    }

    private func revParse(_ flags: [String], in repository: Repository) async throws -> [String] {
        var lines = try await run(["rev-parse"] + flags, in: repository).stdoutText
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" {
            lines.removeLast()
        }
        guard lines.count == flags.count else {
            throw GitError.failed(command: "rev-parse", message: "unexpected output")
        }
        return lines
    }

    private func head(_ repository: Repository) async throws -> RepositoryInfo.Head {
        async let branch = run(["symbolic-ref", "-q", "--short", "HEAD"], in: repository, allowedExits: [1]).stdoutText
        // HEAD names a commit, so it needs no `^{commit}` peel, which costs ~30 ms more on a large repository.
        async let commit = run(["rev-parse", "-q", "--verify", "HEAD"], in: repository, allowedExits: [1]).stdoutText
        let name = try await branch.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = try await commit.trimmingCharacters(in: .whitespacesAndNewlines)
        switch (name.isEmpty, id.isEmpty) {
        case (false, false): return .branch(name)
        case (false, true): return .unborn(name)
        default: return .detached(id)
        }
    }

    /// From `remote.<name>.url`. SSH hosts go through `ssh -G`, which reads `~/.ssh/config` without connecting,
    /// so an alias such as `git@work-github:owner/name.git` maps to its real host.
    func remotes(_ repository: Repository) async throws -> [Remote] {
        let output = try await run(["config", "-z", "--get-regexp", #"^remote\..+\.url$"#], in: repository, allowedExits: [1])
        var hosts: [String: (hostName: String, identityFiles: [String])] = [:]
        var remotes: [Remote] = []
        for record in output.stdout.split(separator: 0) {
            let entry = String(decoding: record, as: UTF8.self)
            guard let newline = entry.firstIndex(of: "\n") else { continue }
            let key = entry[..<newline]
            guard key.hasPrefix("remote."), key.hasSuffix(".url") else { continue }
            let name = String(key.dropFirst("remote.".count).dropLast(".url".count))
            guard var parsed = GitHubRepository.parseRemote(String(entry[entry.index(after: newline)...])) else {
                remotes.append(Remote(name: name, gitHub: nil))
                continue
            }
            var identityFiles: [String] = []
            if parsed.isSSH {
                let alias = parsed.repository.host
                if hosts[alias] == nil {
                    hosts[alias] = await sshConfig(alias) ?? (alias, [])
                }
                parsed.repository.host = hosts[alias]?.hostName ?? alias
                identityFiles = hosts[alias]?.identityFiles ?? []
            }
            // GitHub's SSH endpoint on port 443 (`Hostname ssh.github.com`) is still github.com.
            if parsed.repository.host == "ssh.github.com" {
                parsed.repository.host = "github.com"
            }
            remotes.append(Remote(name: name, gitHub: parsed.repository, identityFiles: identityFiles, httpsUser: parsed.httpsUser))
        }
        return remotes
    }

    /// The real host name and the identity files ssh would use for `alias`.
    private func sshConfig(_ alias: String) async -> (hostName: String, identityFiles: [String])? {
        // A host from a repository's config must not reach ssh as an option such as `-E <file>`.
        guard alias.first?.isLetter == true || alias.first?.isNumber == true,
              alias.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_" }) else { return nil }
        guard let output = try? await runner.run(Command("/usr/bin/ssh", ["-G", alias], timeout: .seconds(5))), output.isSuccess else {
            return nil
        }
        let lines = output.stdoutText.split(separator: "\n")
        guard let host = lines.first(where: { $0.hasPrefix("hostname ") }) else { return nil }
        let files = lines.filter { $0.hasPrefix("identityfile ") }.map { String($0.dropFirst("identityfile ".count)) }
        return (host.dropFirst("hostname ".count).lowercased(), files)
    }
}
