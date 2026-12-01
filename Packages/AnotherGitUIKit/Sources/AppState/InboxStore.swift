import Foundation
import GHAuth
import GitHubAPI
import Observation
import os

let log = Logger(subsystem: "io.github.quangdvn.AnotherGitUI", category: "AppState")

/// One account's inbox: the cached snapshot first, then fresh data from GitHub.
@MainActor
@Observable
public final class InboxStore {
    public enum Banner: Sendable, Equatable {
        case signInAgain(AccountID)
        case ssoRequired(URL)
        case partialResults(organizations: Int)
        case rateLimited(until: Date)
        case failed(String)
    }

    public let account: AccountID
    public private(set) var inbox: Inbox?
    public private(set) var banner: Banner?
    public private(set) var isRefreshing = false

    @ObservationIgnored private let files: any FileStore
    @ObservationIgnored private let fetch: @Sendable () async throws -> InboxResult

    static let fileName = "inbox.json"

    public init(account: AccountID, files: any FileStore, fetch: @escaping @Sendable () async throws -> InboxResult) {
        self.account = account
        self.files = files
        self.fetch = fetch
    }

    /// Shows the cached inbox, unless fresher data is already loaded.
    public func showSnapshot() {
        guard inbox == nil,
              let data = files.read(Self.fileName, for: account),
              let cached = try? Self.decoder.decode(Inbox.self, from: data)
        else {
            return
        }
        inbox = cached
        log.notice("inbox: snapshot shown reviewRequested=\(cached[.reviewRequested].totalCount, privacy: .public) age=\(Int(-cached.fetchedAt.timeIntervalSinceNow), privacy: .public)s")
    }

    public func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        log.notice("inbox: refreshing")
        let started = ContinuousClock.now
        do {
            let result = try await fetch()
            inbox = result.inbox
            banner = result.ssoPartialOrganizations.isEmpty ? nil : .partialResults(organizations: result.ssoPartialOrganizations.count)
            let counts = InboxSection.allCases.map { "\($0.rawValue)=\(result.inbox[$0].totalCount)" }.joined(separator: " ")
            let milliseconds = Int((ContinuousClock.now - started) / .milliseconds(1))
            log.notice("inbox: refreshed \(counts, privacy: .public) cost=\(result.cost, privacy: .public) remaining=\(result.remaining, privacy: .public) in \(milliseconds, privacy: .public) ms")
            do {
                try await files.write(Self.encoder.encode(result.inbox), Self.fileName, for: account)
            } catch {
                log.error("inbox: snapshot not saved: \(error.localizedDescription, privacy: .public)")
            }
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            banner = Self.banner(for: error, account: account)
            log.error("inbox: refresh failed: \(String(describing: error), privacy: .private)")
        }
    }

    static func banner(for error: any Error, account: AccountID) -> Banner {
        switch error as? GitHubError {
        case .unauthorized: .signInAgain(account)
        case .ssoRequired(let url): .ssoRequired(url)
        case .rateLimited(let resetAt): .rateLimited(until: resetAt)
        default: .failed(error.localizedDescription)
        }
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
