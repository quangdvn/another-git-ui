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
    public private(set) var inbox: Inbox? {
        didSet { keepAgentsOnlyWhereThereAreAgents() }
    }
    public private(set) var banner: Banner?
    public private(set) var isRefreshing = false
    /// Pins and snoozes in Up Next (M9).
    public private(set) var marks: UpNextMarks {
        didSet { keepAgentsOnlyWhereThereAreAgents() }
    }
    /// Unread notifications that reply to the viewer, about pull requests (M9).
    public private(set) var replies: [NotificationThread] = [] {
        didSet { keepAgentsOnlyWhereThereAreAgents() }
    }
    /// Open pull requests replied to that aren't in a section, read once per refresh.
    public private(set) var others: [PullRequestSummary] = [] {
        didSet { keepAgentsOnlyWhereThereAreAgents() }
    }
    /// The lists showing only coding agents' pull requests (M9). A list leaves it once it has none, so the filter never
    /// waits unseen to come back with the next one.
    public private(set) var agentsOnly: Set<InboxList> = []

    @ObservationIgnored private let files: any FileStore
    @ObservationIgnored private let fetch: @Sendable () async throws -> InboxResult
    @ObservationIgnored private let lookUp: @Sendable ([PullRequestReference]) async throws -> [PullRequestSummary]
    /// Keys of the pull requests looked up since the last refresh, open or not.
    @ObservationIgnored private var lookedUp: Set<String> = []
    /// Counts the full look-ups a refresh starts, and the latest one whose answer was taken, so an answer to an older
    /// look-up never replaces a newer one's.
    @ObservationIgnored private var lookUpGeneration = 0
    @ObservationIgnored private var takenGeneration = 0
    @ObservationIgnored private var saving: Task<Void, Never>?
    /// The latest save of the marks, for tests to wait on.
    var savingMarks: Task<Void, Never>? { saving }

    static let fileName = "inbox.json"
    static let marksFileName = "up-next.json"

    public init(
        account: AccountID, files: any FileStore, fetch: @escaping @Sendable () async throws -> InboxResult,
        lookUp: @escaping @Sendable ([PullRequestReference]) async throws -> [PullRequestSummary] = { _ in [] }
    ) {
        self.account = account
        self.files = files
        self.fetch = fetch
        self.lookUp = lookUp
        marks = files.read(Self.marksFileName, for: account).flatMap { try? Self.decoder.decode(UpNextMarks.self, from: $0) } ?? UpNextMarks()
    }

    /// The inbox ranked by what's blocking someone, now.
    public var upNext: UpNext {
        guard let inbox else { return .empty }
        return UpNext.rank(inbox, others: others, replies: replies, viewer: account.login, marks: marks)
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
            let listed = Dictionary((InboxSection.allCases.flatMap { result.inbox[$0].pullRequests } + others).map { ($0.id, $0) }) { first, _ in first }
            let pruned = marks.pruned(listed: listed, now: .now)
            if pruned != marks {
                marks = pruned
                saveMarks()
            }
            do {
                try await files.write(Self.encoder.encode(result.inbox), Self.fileName, for: account)
            } catch {
                log.error("inbox: snapshot not saved: \(error.localizedDescription, privacy: .public)")
            }
            await lookUpReplies(again: true)
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            banner = Self.banner(for: error, account: account)
            log.error("inbox: refresh failed: \(String(describing: error), privacy: .private)")
        }
    }

    // MARK: Up Next (M9)

    public func pin(_ ids: Set<PullRequestSummary.ID>, _ isPinned: Bool) {
        for id in ids {
            marks.pin(id, isPinned)
        }
        saveMarks()
    }

    public func snooze(_ ids: Set<PullRequestSummary.ID>, _ snooze: UpNextMarks.Snooze, now: Date = .now) {
        for pullRequest in listed where ids.contains(pullRequest.id) {
            marks.snooze(pullRequest, snooze, now: now)
        }
        saveMarks()
    }

    public func unsnooze(_ ids: Set<PullRequestSummary.ID>) {
        for id in ids {
            marks.unsnooze(id)
        }
        saveMarks()
    }

    /// Takes the unread notifications the poller read, keeps those that reply to the viewer, and looks up the pull
    /// requests they're about that no section lists.
    public func takeNotifications(_ threads: [NotificationThread]) async {
        let replies = threads.filter { thread in
            thread.unread && thread.subject.type == "PullRequest" && UpNext.replyReasons.contains(thread.reason) && thread.pullRequest != nil
        }
        if replies != self.replies {
            self.replies = replies
        }
        await lookUpReplies(again: false)
    }

    /// The sections' pull requests, then the others, each once.
    private var listed: [PullRequestSummary] {
        var seen = Set<PullRequestSummary.ID>()
        let sections = InboxSection.allCases.flatMap { inbox?[$0].pullRequests ?? [] }
        return (sections + others).filter { seen.insert($0.id).inserted }
    }

    /// A pull request from a section or Up Next's replies.
    public func pullRequest(_ id: PullRequestSummary.ID) -> PullRequestSummary? {
        listed.first { $0.id == id }
    }

    // MARK: The Agents filter (M9)

    /// The pull requests a list shows: a section's, or Up Next's outside the snoozed.
    public func pullRequests(in list: InboxList) -> [PullRequestSummary] {
        switch list {
        case .upNext: upNext.sections.flatMap(\.items).map(\.pullRequest)
        case .section(let section): inbox?[section].pullRequests ?? []
        }
    }

    /// Turns the filter on only for a list with coding agents' pull requests to show. Returns the selection to keep:
    /// none if the filter hides it, as `reveal` would take it for a new choice and turn the filter off again.
    @discardableResult
    public func setAgentsOnly(_ list: InboxList, _ isOn: Bool, keeping selection: PullRequestSummary.ID? = nil) -> PullRequestSummary.ID? {
        if !isOn {
            agentsOnly.remove(list)
        } else if hasAgents(list) {
            agentsOnly.insert(list)
        }
        guard agentsOnly.contains(list), let selection else { return selection }
        return pullRequest(selection)?.agent?.isAgent == true ? selection : nil
    }

    /// Turns a list's filter off when it hides the pull request chosen there, as from ⌘K or a link.
    public func reveal(_ id: PullRequestSummary.ID?, in list: InboxList) {
        guard let id, agentsOnly.contains(list), let pullRequest = pullRequest(id), pullRequest.agent?.isAgent != true else { return }
        agentsOnly.remove(list)
    }

    private func hasAgents(_ list: InboxList) -> Bool {
        pullRequests(in: list).contains { $0.agent?.isAgent == true }
    }

    private func keepAgentsOnlyWhereThereAreAgents() {
        guard !agentsOnly.isEmpty else { return }
        let kept = agentsOnly.filter(hasAgents)
        if kept != agentsOnly {
            agentsOnly = kept
        }
    }

    /// Looks up the replied-to pull requests that aren't in a section: each once between refreshes, or all of them
    /// `again` after a refresh, in one query (1 point). Closed and merged ones come back as nothing. An answer changes
    /// the list as it is when it comes, unless a full look-up that started later has already answered.
    func lookUpReplies(again: Bool) async {
        guard inbox != nil else { return }
        if again {
            lookedUp = []
            lookUpGeneration += 1
        }
        let generation = lookUpGeneration
        let missing = wantedReplies.filter { !lookedUp.contains($0.key) }
        if !missing.isEmpty {
            lookedUp.formUnion(missing.keys)
            do {
                let found = try await lookUp(Array(missing.values))
                log.notice("inbox: replies looked up=\(missing.count, privacy: .public) open=\(found.count, privacy: .public)")
                if generation >= takenGeneration {
                    takenGeneration = generation
                    let updated = others.filter { missing[$0.reference.key] == nil } + found
                    if updated != others {
                        others = updated
                    }
                }
            } catch {
                // A newer full look-up owns `lookedUp` now.
                if generation == lookUpGeneration {
                    lookedUp.subtract(missing.keys)
                }
                if !(error is CancellationError) {
                    log.error("inbox: replies not looked up: \(String(describing: error), privacy: .private)")
                }
            }
        }
        let wanted = wantedReplies
        let kept = others.filter { wanted[$0.reference.key] != nil }
        if kept != others {
            others = kept
        }
    }

    /// The pull requests replied to that no section lists, by key, as the replies and the sections are now.
    private var wantedReplies: [String: PullRequestReference] {
        guard let inbox else { return [:] }
        let inSections = Set(InboxSection.allCases.flatMap { inbox[$0].pullRequests.map(\.reference.key) })
        var wanted: [String: PullRequestReference] = [:]
        for reference in replies.compactMap(\.pullRequest) where !inSections.contains(reference.key) {
            wanted[reference.key] = reference
        }
        return wanted
    }

    /// Writes the marks in the order they changed.
    private func saveMarks() {
        let data = try? Self.encoder.encode(marks)
        let previous = saving
        saving = Task { [files, account] in
            await previous?.value
            guard let data else { return }
            do {
                try await files.write(data, Self.marksFileName, for: account)
            } catch {
                log.error("inbox: up next marks not saved: \(error.localizedDescription, privacy: .public)")
            }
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
