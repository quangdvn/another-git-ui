import Foundation
import GitEngine
import GitHubAPI

/// A link into the app: `another-git-ui://pr/<owner>/<repo>/<number>` or `another-git-ui://repo?path=<folder>`.
public enum DeepLink: Equatable, Sendable {
    case pullRequest(owner: String, name: String, number: Int)
    case repository(path: String)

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
            guard parts.count == 4, let number = Int(parts[3]), number > 0,
                  parts[1].allSatisfy(Self.isNameCharacter), parts[2].allSatisfy(Self.isNameCharacter)
            else {
                return nil
            }
            self = .pullRequest(owner: parts[1], name: parts[2], number: number)
        case "repo":
            guard parts.count == 1,
                  let path = components.queryItems?.first(where: { $0.name == "path" })?.value.map({ ($0 as NSString).expandingTildeInPath }),
                  path.hasPrefix("/")
            else {
                return nil
            }
            self = .repository(path: path)
        default:
            return nil
        }
    }

    /// The link to a pull request; nil when its repository isn't `owner/name`.
    public init?(pullRequest: PullRequestSummary) {
        let parts = pullRequest.repository.split(separator: "/").map(String.init)
        guard parts.count == 2 else { return nil }
        self = .pullRequest(owner: parts[0], name: parts[1], number: pullRequest.number)
    }

    public var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        switch self {
        case .pullRequest(let owner, let name, let number):
            components.host = "pr"
            components.path = "/\(owner)/\(name)/\(number)"
        case .repository(let path):
            components.host = "repo"
            components.queryItems = [URLQueryItem(name: "path", value: path)]
        }
        return components.url!
    }

    /// Owners and repository names on GitHub use letters, digits, `-`, `_` and `.`.
    private static func isNameCharacter(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || "-_.".contains(character))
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
        case .pullRequest(let owner, let name, let number):
            let repository = "\(owner)/\(name)"
            if let inbox = inbox?.inbox {
                for section in InboxSection.allCases {
                    if let summary = inbox[section].pullRequests.first(where: { $0.number == number && $0.repository.lowercased() == repository.lowercased() }) {
                        navigation.show(summary.id, in: section)
                        log.notice("deep-link: pull request from the inbox")
                        return .opened
                    }
                }
            }
            guard let account = accounts.selection, let client = client(forHost: account.host) else {
                return .failed("Sign in with gh first, then check again in Setup.")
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
        }
    }
}
