import Foundation

/// An account gh is signed in to, identified by host and login.
public struct AccountID: Hashable, Sendable, Codable, CustomStringConvertible {
    public var host: String
    public var login: String

    public init(host: String, login: String) {
        self.host = host
        self.login = login
    }

    public var description: String { "\(login)@\(host)" }
}

/// One entry of `gh auth status --json hosts`. gh never includes tokens in that output.
public struct GhAccount: Sendable, Hashable, Identifiable {
    public enum Status: Sendable, Hashable {
        case ok
        case timedOut
        case failed(String)
    }

    /// `repo` covers private repos and notifications; `read:org` covers org and team data.
    public static let requiredScopes = ["repo", "read:org"]

    public var id: AccountID
    public var isActive: Bool
    public var status: Status
    /// `keyring`, an env var name, or the path of gh's hosts file.
    public var tokenSource: String
    /// Empty when gh reports no scopes (e.g. fine-grained tokens); not checked then.
    public var scopes: [String]
    public var gitProtocol: String

    public init(id: AccountID, isActive: Bool, status: Status, tokenSource: String, scopes: [String], gitProtocol: String) {
        self.id = id
        self.isActive = isActive
        self.status = status
        self.tokenSource = tokenSource
        self.scopes = scopes
        self.gitProtocol = gitProtocol
    }

    public var host: String { id.host }
    public var login: String { id.login }

    public var missingScopes: [String] {
        scopes.isEmpty ? [] : Self.requiredScopes.filter { !scopes.contains($0) }
    }

    /// The command the user runs in a terminal to fix this account, if any.
    public var fixCommand: String? {
        switch status {
        case .failed:
            "gh auth login -h \(host)"
        case .timedOut:
            nil
        case .ok:
            missingScopes.isEmpty ? nil : "gh auth refresh -h \(host) -s \(missingScopes.joined(separator: ","))"
        }
    }
}

extension GhAccount {
    /// Decodes `gh auth status --json hosts`: github.com first, other hosts by name, gh's order within a host.
    public static func decodeStatus(_ data: Data) throws -> [GhAccount] {
        struct Status: Decodable {
            var hosts: [String: [Entry]]
        }
        struct Entry: Decodable {
            var host: String
            var login: String
            var active: Bool?
            var state: String
            var error: String?
            var tokenSource: String?
            var scopes: String?
            var gitProtocol: String?
        }

        let status: Status
        do {
            status = try JSONDecoder().decode(Status.self, from: data)
        } catch {
            throw GHAuthError.unreadableOutput("gh auth status --json hosts")
        }

        let hosts = status.hosts.keys.sorted { lhs, rhs in
            if lhs == "github.com" || rhs == "github.com" {
                return lhs == "github.com" && rhs != "github.com"
            }
            return lhs < rhs
        }
        // gh lists each host's active account first. A fixed order keeps lists still when that changes (CR-05). Logins
        // are ASCII, so the comparison isn't localized: the order doesn't depend on the user's locale or on ICU (BF-15).
        return hosts.flatMap { host in
            status.hosts[host, default: []].sorted { $0.login.compare($1.login, options: [.caseInsensitive, .numeric]) == .orderedAscending }.map { entry in
                let accountStatus: GhAccount.Status = switch entry.state {
                case "success": .ok
                case "timeout": .timedOut
                default: .failed(entry.error ?? "gh reports the state \"\(entry.state)\"")
                }
                return GhAccount(
                    id: AccountID(host: entry.host, login: entry.login),
                    isActive: entry.active ?? false,
                    status: accountStatus,
                    tokenSource: entry.tokenSource ?? "",
                    scopes: (entry.scopes ?? "")
                        .split(separator: ",")
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty },
                    gitProtocol: entry.gitProtocol ?? ""
                )
            }
        }
    }
}

extension [GhAccount] {
    /// After `gh auth switch`: `account` is gh's active account on its host, and no other account there is.
    public mutating func markActive(_ account: AccountID) {
        for index in indices where self[index].id.host == account.host {
            self[index].isActive = self[index].id == account
        }
    }
}
