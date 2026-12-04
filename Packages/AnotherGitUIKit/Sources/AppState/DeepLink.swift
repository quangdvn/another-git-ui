import Foundation
import GitEngine
import GitHubAPI

/// A link into the app: `another-git-ui://pr/<owner>/<repo>/<number>` (with `?host=<host>` for GHES or GHE.com),
/// `another-git-ui://repo?path=<folder>`, or, from an editor (M8), `another-git-ui://blame?line=<n>&path=<file>` and
/// `another-git-ui://history?line=<n>&path=<file>`.
public enum DeepLink: Equatable, Sendable {
    /// `host` is nil for github.com, or when the link didn't say: then the shown account's host.
    case pullRequest(owner: String, name: String, number: Int, host: String? = nil)
    case repository(path: String)
    /// A file's blame, at a line when there's one.
    case blame(path: String, line: Int?)
    /// A line's history, or the file's without a line.
    case history(path: String, line: Int?)

    public static let scheme = "another-git-ui"

    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else {
            return nil
        }
        // `another-git-ui://pr/…` puts "pr" in the host; `another-git-ui:///pr/…` puts it in the path.
        let parts = ([components.host ?? ""] + components.path.split(separator: "/").map(String.init)).filter { !$0.isEmpty }
        switch parts.first {
        case "pr":
            let host = components.queryItems?.first(where: { $0.name == "host" })?.value?.lowercased()
            guard parts.count == 4, let number = Int(parts[3]), number > 0,
                  parts[1].allSatisfy(Self.isNameCharacter), parts[2].allSatisfy(Self.isNameCharacter),
                  host.map(Self.isHostName) ?? true
            else {
                return nil
            }
            self = .pullRequest(owner: parts[1], name: parts[2], number: number, host: host == "github.com" ? nil : host)
        case "repo":
            guard parts.count == 1,
                  let path = components.queryItems?.first(where: { $0.name == "path" })?.value.map({ ($0 as NSString).expandingTildeInPath }),
                  path.hasPrefix("/")
            else {
                return nil
            }
            self = .repository(path: path)
        case "blame", "history":
            guard parts.count == 1, let (path, line) = Self.fileAndLine(url) else { return nil }
            self = parts[0] == "blame" ? .blame(path: path, line: line) : .history(path: path, line: line)
        default:
            return nil
        }
    }

    /// An editor link's file and line. `path` comes last and runs to the link's end, so `&` and `#` in a name stay
    /// in it; what `open` percent-encodes, such as spaces, is decoded.
    private static func fileAndLine(_ url: URL) -> (String, Int?)? {
        let text = url.absoluteString
        guard let query = text.firstIndex(of: "?").map({ text[text.index(after: $0)...] }),
              let start = query.ranges(of: "path=").first(where: { $0.lowerBound == query.startIndex || query[query.index(before: $0.lowerBound)] == "&" })
        else {
            return nil
        }
        let raw = String(query[start.upperBound...])
        let path = ((raw.removingPercentEncoding ?? raw) as NSString).expandingTildeInPath
        guard path.hasPrefix("/"), path.count > 1, let before = URLComponents(string: "x:?" + query[..<start.lowerBound]) else { return nil }
        // A line, when the link names one, counts from 1.
        guard let value = before.queryItems?.first(where: { $0.name == "line" })?.value else { return (path, nil) }
        guard let line = Int(value), line > 0 else { return nil }
        return (path, line)
    }

    /// The link to a pull request, naming its host unless that's github.com; nil when its repository isn't `owner/name`.
    public init?(pullRequest: PullRequestSummary) {
        let parts = pullRequest.repository.split(separator: "/").map(String.init)
        guard parts.count == 2 else { return nil }
        let host = pullRequest.url.host()?.lowercased()
        self = .pullRequest(owner: parts[0], name: parts[1], number: pullRequest.number, host: host == "github.com" ? nil : host)
    }

    public var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        switch self {
        case .pullRequest(let owner, let name, let number, let host):
            components.host = "pr"
            components.path = "/\(owner)/\(name)/\(number)"
            if let host {
                components.queryItems = [URLQueryItem(name: "host", value: host)]
            }
        case .repository(let path):
            components.host = "repo"
            components.queryItems = [URLQueryItem(name: "path", value: path)]
        case .blame(let path, let line), .history(let path, let line):
            let kind = if case .blame = self { "blame" } else { "history" }
            let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "&#%?"))) ?? path
            return URL(string: "\(Self.scheme)://\(kind)?" + (line.map { "line=\($0)&" } ?? "") + "path=" + encoded)!
        }
        return components.url!
    }

    /// Owners and repository names on GitHub use letters, digits, `-`, `_` and `.`.
    private static func isNameCharacter(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || "-_.".contains(character))
    }

    /// A DNS name such as `git.example.com` or `acme.ghe.com`: no port, path or user.
    private static func isHostName(_ host: String) -> Bool {
        host.contains(".") && !host.hasPrefix(".") && !host.hasPrefix("-")
            && host.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }
    }
}

/// What opening a link did.
public enum LinkOutcome: Equatable, Sendable {
    case opened
    /// The folder isn't linked yet. Any app or web page can send a link, so the user confirms before git runs there.
    case confirmRepository(path: String)
    case failed(String)
}

extension AppModel {
    /// Shows a pull request (selected in its inbox section when it's there, else looked up with the selected
    /// account) or a linked repository.
    @discardableResult
    public func open(_ link: DeepLink) async -> LinkOutcome {
        switch link {
        case .pullRequest(let owner, let name, let number, let linkHost):
            let repository = "\(owner)/\(name)"
            guard let host = linkHost ?? accounts.selection?.host else {
                return .failed("Sign in with gh first, then check again in Setup.")
            }
            if accounts.selection?.host == host, let inbox = inbox?.inbox {
                for section in InboxSection.allCases {
                    if let summary = inbox[section].pullRequests.first(where: { $0.number == number && $0.repository.lowercased() == repository.lowercased() }) {
                        navigation.show(summary.id, in: section)
                        log.notice("deep-link: pull request from the inbox")
                        return .opened
                    }
                }
            }
            guard let client = client(forHost: host) else {
                return .failed("No gh account is signed in to \(host). Run `gh auth login -h \(host)`, then check again in Setup.")
            }
            do {
                let summary = try await client.pullRequestSummary(repository: repository, number: number)
                navigation.sidebar = .pullRequest(summary)
                log.notice("deep-link: pull request looked up")
                return .opened
            } catch {
                log.error("deep-link: pull request lookup failed: \(String(describing: error), privacy: .private)")
                return .failed(error.localizedDescription)
            }
        case .repository(let path):
            let resolved = Git.resolved(path)
            guard let repository = repositories.repositories.first(where: { $0.path == resolved }) else {
                log.notice("deep-link: repository not linked; asking first")
                return .confirmRepository(path: resolved)
            }
            navigation.sidebar = .repository(repository)
            log.notice("deep-link: repository")
            return .opened
        case .blame(let path, let line), .history(let path, let line):
            let file = Git.resolved(path)
            guard let root = Self.worktreeRoot(of: file) else {
                return .failed("\(path) isn't in a git repository.")
            }
            guard let repository = repositories.repositories.first(where: { $0.path == root && !$0.isBare }) else {
                log.notice("deep-link: file's repository not linked; asking first")
                return .confirmRepository(path: root)
            }
            let relative = String(file.dropFirst(root.count + 1))
            let target: RepositoryPaletteTarget = if case .blame = link {
                .blame(path: relative, line: line)
            } else if let line {
                .lineHistory(path: relative, line: line)
            } else {
                .file(path: relative)
            }
            navigation.sidebar = .repository(repository)
            self.repository(repository).request(target)
            log.notice("deep-link: \(target.id.prefix { $0 != ":" }, privacy: .public) from an editor")
            return .opened
        }
    }

    /// The worktree holding `file`: the nearest folder above it with a `.git` folder, or a worktree's or submodule's
    /// `.git` file. Found without git, which runs only in a repository the user has added.
    nonisolated static func worktreeRoot(of file: String) -> String? {
        var folder = (file as NSString).deletingLastPathComponent
        while folder.count > 1 {
            if FileManager.default.fileExists(atPath: folder + "/.git") {
                return folder
            }
            folder = (folder as NSString).deletingLastPathComponent
        }
        return nil
    }
}
