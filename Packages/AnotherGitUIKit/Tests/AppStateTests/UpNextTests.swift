import Foundation
import GHAuth
import GitHubAPI
import Synchronization
import Testing
@testable import AppState

/// M9 step 1: Up Next's groups, reasons, order, pins and snoozes.
@MainActor
@Suite struct UpNextTests {
    static let viewer = "octo-one"
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func day(_ days: Double) -> Date {
        now.addingTimeInterval(days * 86_400)
    }

    static func pr(
        _ id: String, author: String = viewer, number: Int = 1, repository: String = "octo-org/app", draft: Bool = false,
        decision: PullRequestSummary.ReviewDecision? = nil, checks: PullRequestSummary.CheckState? = nil,
        mergeable: PullRequestSummary.Mergeable? = .mergeable, state: PullRequestSummary.MergeState? = .clean,
        permission: PullRequestSummary.Permission? = .write, updated: Double = -1, created: Double? = nil, head: String? = "h1",
        review: PullRequestSummary.ViewerReview? = nil, events: [PullRequestSummary.ReviewRequestEvent]? = nil
    ) -> PullRequestSummary {
        PullRequestSummary(
            id: id, number: number, title: id, url: URL(string: "https://github.com/\(repository)/pull/\(number)")!, isDraft: draft,
            updatedAt: day(updated), repository: repository, author: author, authorAvatarURL: nil, reviewDecision: decision,
            checkState: checks, additions: 1, deletions: 1, commentCount: 0, createdAt: created.map(day), baseRefName: "main",
            headRefOid: head, mergeable: mergeable, mergeState: state, viewerPermission: permission, viewerLatestReview: review,
            reviewRequestEvents: events
        )
    }

    static func inbox(
        requested: [PullRequestSummary] = [], authored: [PullRequestSummary] = [], assigned: [PullRequestSummary] = [],
        mentioned: [PullRequestSummary] = []
    ) -> Inbox {
        Inbox(sections: [
            .reviewRequested: .init(totalCount: requested.count, pullRequests: requested),
            .authored: .init(totalCount: authored.count, pullRequests: authored),
            .assigned: .init(totalCount: assigned.count, pullRequests: assigned),
            .mentioned: .init(totalCount: mentioned.count, pullRequests: mentioned),
        ], fetchedAt: now)
    }

    static func thread(_ id: String, _ reason: String, repository: String = "octo-org/app", number: Int, updated: Double = -1, unread: Bool = true) -> NotificationThread {
        NotificationThread(
            id: id, reason: reason, unread: unread, updatedAt: day(updated),
            subject: .init(title: id, url: URL(string: "https://api.github.com/repos/\(repository)/pulls/\(number)"), type: "PullRequest"),
            repository: .init(fullName: repository)
        )
    }

    static func rank(_ inbox: Inbox, others: [PullRequestSummary] = [], replies: [NotificationThread] = [], marks: UpNextMarks = UpNextMarks(), at now: Date = now) -> UpNext {
        UpNext.rank(inbox, others: others, replies: replies, viewer: viewer, marks: marks, now: now)
    }

    static func groups(_ upNext: UpNext) -> [UpNext.Group: [String]] {
        Dictionary(uniqueKeysWithValues: upNext.sections.map { ($0.group, $0.items.map(\.id)) })
    }

    @Test func eachPullRequestGoesInTheFirstGroupThatFits() {
        let ready = Self.pr("ready", decision: .approved, checks: .success)
        let blocked = Self.pr("blocked", checks: .failure, state: .unstable)
        let waiting = Self.pr("waiting", decision: .reviewRequired, state: .blocked)
        let draft = Self.pr("draft", draft: true, state: .draft)
        let review = Self.pr("review", author: "octo-two", number: 2, decision: .reviewRequired, state: .blocked)
        let replied = Self.pr("replied", author: "octo-three", number: 3)
        let assignedOnly = Self.pr("assigned", author: "octo-four", number: 4)
        let inbox = Self.inbox(requested: [review], authored: [ready, blocked, waiting, draft], assigned: [assignedOnly, ready], mentioned: [replied])

        let upNext = Self.rank(inbox, replies: [Self.thread("t3", "mention", number: 3)])

        #expect(upNext.sections.map(\.group) == [.readyToMerge, .blocked, .needsReview, .replies, .waiting, .drafts])
        #expect(Self.groups(upNext) == [
            .readyToMerge: ["ready"], .blocked: ["blocked"], .needsReview: ["review"], .replies: ["replied"],
            .waiting: ["waiting"], .drafts: ["draft"],
        ], "each once, and an assignment with nothing unread stays out")
        #expect(upNext.waitingOnViewer == 4)
    }

    @Test func readyToMergeNeedsPermissionAndACleanMerge() {
        let approved = Self.pr("approved", decision: .approved, checks: .success, updated: -1)
        let noRules = Self.pr("no-rules", updated: -2)
        let theirRepository = Self.pr("theirs", permission: .read, updated: -3)
        let hooks = Self.pr("hooks", state: .hasHooks, updated: -4)

        let upNext = Self.rank(Self.inbox(authored: [theirRepository, hooks, noRules, approved]))

        let ready = upNext.sections.first { $0.group == .readyToMerge }?.items
        #expect(ready?.map(\.id) == ["approved", "no-rules", "hooks"], "newest activity first")
        #expect(ready?.first?.reasons == [.approved, .checksPassed])
        #expect(ready?[1].reasons == [.noReviewRequired])
        let waiting = upNext.sections.first { $0.group == .waiting }?.items
        #expect(waiting?.map(\.id) == ["theirs"])
        #expect(waiting?.first?.reasons == [.waitingForMaintainer], "a clean pull request in someone else's repository waits on them")
    }

    @Test func blockedSaysEveryReason() {
        let everything = Self.pr("everything", decision: .changesRequested, checks: .error, mergeable: .conflicting, state: .dirty)
        let behind = Self.pr("behind", state: .behind, updated: -2)
        let rule = Self.pr("rule", decision: .approved, checks: .success, state: .blocked, updated: -3)
        let waitingOnReview = Self.pr("review-required", decision: .reviewRequired, state: .blocked, updated: -4)

        let upNext = Self.rank(Self.inbox(authored: [everything, behind, rule, waitingOnReview]))

        let blocked = upNext.sections.first { $0.group == .blocked }?.items
        #expect(blocked?.map(\.id) == ["everything", "behind", "rule"])
        #expect(blocked?[0].reasons == [.checksFailing, .conflicts(base: "main"), .changesRequested])
        #expect(blocked?[1].reasons == [.behind(base: "main")])
        #expect(blocked?[2].reasons == [.branchRule], "approved and passing, yet blocked")
        #expect(Self.groups(upNext)[.waiting] == ["review-required"], "blocked by a missing review is waiting, not blocked")
    }

    @Test func reviewRequestsComeOldestFirstAndSayWhatsNew() {
        let named = Self.pr("named", author: "octo-two", number: 2, created: -9, head: "h2",
                            review: .init(state: "COMMENTED", submittedAt: Self.day(-5), commit: "h1"),
                            events: [.init(date: Self.day(-6), reviewer: "core", isTeam: true), .init(date: Self.day(-2), reviewer: "Octo-One", isTeam: false),
                                     .init(date: Self.day(-1), reviewer: "octo-three", isTeam: false)])
        let team = Self.pr("team", author: "octo-two", number: 3, created: -9, events: [.init(date: Self.day(-4), reviewer: "core", isTeam: true)])
        let unknown = Self.pr("unknown", author: "octo-two", number: 4, created: -3,
                              review: .init(state: "PENDING", submittedAt: nil, commit: "h0"))

        let upNext = Self.rank(Self.inbox(requested: [named, team, unknown]))

        let items = upNext.sections.first { $0.group == .needsReview }?.items
        #expect(items?.map(\.id) == ["team", "unknown", "named"])
        #expect(items?[0].reasons == [.requested(Self.day(-4))], "a team's request when none names the viewer")
        #expect(items?[1].reasons == [.requested(Self.day(-3))], "the creation without requests; a pending review isn't one")
        #expect(items?[2].reasons == [.requested(Self.day(-2)), .newCommitsSinceReview], "the request naming the viewer, whatever its case")
    }

    @Test func repliesAreUnreadMentionsAndCommentsOnOpenPullRequests() {
        let mentioned = Self.pr("mentioned", author: "octo-two", number: 2)
        let commented = Self.pr("commented", author: "octo-two", number: 3, repository: "Octo-Org/Lib")
        let requested = Self.pr("requested", author: "octo-two", number: 4)
        let mine = Self.pr("mine", number: 5)
        let replies = [
            Self.thread("t2", "mention", number: 2, updated: -3),
            Self.thread("t3", "comment", repository: "octo-org/lib", number: 3, updated: -1),
            Self.thread("t4", "team_mention", number: 4),
            Self.thread("t5", "comment", number: 5),
            Self.thread("t6", "author", number: 6),
            Self.thread("t7", "mention", number: 7, unread: false),
        ]
        let others = [commented, Self.pr("read", author: "octo-two", number: 7)]

        let upNext = Self.rank(Self.inbox(requested: [requested], authored: [mine], mentioned: [mentioned]), others: others, replies: replies)

        let items = upNext.sections.first { $0.group == .replies }?.items
        #expect(items?.map(\.id) == ["commented", "mentioned"], "newest reply first")
        #expect(items?.map(\.reasons) == [[.newComments], [.mentioned]])
        #expect(Self.groups(upNext)[.needsReview] == ["requested"], "a review request wins over a mention")
        #expect(Self.groups(upNext)[.readyToMerge] == ["mine"])
    }

    /// From step 2's review: where reviews aren't required, GitHub's decision is nil, so the reviewers say it.
    @Test func whereReviewsArentRequiredTheReviewersSayWhetherItsReadyOrBlocked() {
        var approved = Self.pr("approved", updated: -1)
        approved.reviewersVerdict = .approved
        var sentBack = Self.pr("sent-back", updated: -2)
        sentBack.reviewersVerdict = .changesRequested

        let upNext = Self.rank(Self.inbox(authored: [approved, sentBack]))

        #expect(upNext.sections.first { $0.group == .readyToMerge }?.items.map(\.reasons) == [[.approved]])
        #expect(upNext.sections.first { $0.group == .blocked }?.items.map(\.reasons) == [[.changesRequested]])
    }

    @Test func waitingSaysWhatItWaitsFor() {
        let checks = Self.pr("checks", decision: .reviewRequired, checks: .pending, state: .blocked, updated: -1)
        let unknown = Self.pr("unknown", mergeable: .unknown, state: .unknown, updated: -2)

        let items = Self.rank(Self.inbox(authored: [checks, unknown])).sections.first { $0.group == .waiting }?.items

        #expect(items?.map(\.reasons) == [[.waitingForReview, .checksRunning], [.mergeabilityUnknown]])
    }

    @Test func pinnedComeFirstAndSnoozedStayHiddenUntilTheirTime() {
        let blocked = Self.pr("blocked", checks: .failure, state: .unstable, updated: -1)
        let ready = Self.pr("ready", updated: -2)
        let review = Self.pr("review", author: "octo-two", number: 2, head: "h1", events: [])
        let inbox = Self.inbox(requested: [review], authored: [blocked, ready])
        var marks = UpNextMarks()
        marks.pin("blocked", true)
        marks.snooze(ready, .day, now: Self.now)
        marks.snooze(review, .nextPush, now: Self.now)

        let upNext = Self.rank(inbox, marks: marks)
        #expect(upNext.sections.map(\.group) == [.pinned])
        #expect(upNext.sections.first?.items.map(\.group) == [.blocked], "a pinned one keeps its group and reasons")
        #expect(upNext.snoozed.map(\.id) == ["review", "ready"])
        #expect(upNext.waitingOnViewer == 1)

        let later = Self.rank(inbox, marks: marks, at: Self.day(1.1))
        #expect(Self.groups(later)[.readyToMerge] == ["ready"], "back after a day")
        var pushed = review
        pushed.headRefOid = "h2"
        let afterPush = Self.rank(Self.inbox(requested: [pushed], authored: [blocked, ready]), marks: marks)
        #expect(Self.groups(afterPush)[.needsReview] == ["review"], "back after the next push")
    }

    @Test func marksThatNoLongerDoAnythingArePruned() {
        let listed = Self.pr("listed", head: "h1")
        let moved = Self.pr("moved", head: "h2")
        var marks = UpNextMarks()
        marks.pin("pinned-gone", true)
        marks.snooze(Self.pr("week"), .week, now: Self.now)
        marks.snooze(Self.pr("expired"), .day, now: Self.day(-2))
        marks.snooze(listed, .nextPush, now: Self.now)
        marks.snooze(Self.pr("moved", head: "h1"), .nextPush, now: Self.now)
        marks.snooze(Self.pr("closed"), .nextPush, now: Self.day(-31))
        marks.snooze(Self.pr("unlisted"), .nextPush, now: Self.day(-29))
        marks.pin("pinned-moved", true)
        marks.snooze(Self.pr("pinned-moved", head: "h1"), .nextPush, now: Self.now)
        let pinnedMoved = Self.pr("pinned-moved", head: "h2")

        let pruned = marks.pruned(listed: ["listed": listed, "moved": moved, "pinned-moved": pinnedMoved], now: Self.now)

        #expect(Set(pruned.marks.keys) == ["pinned-gone", "week", "listed", "unlisted", "pinned-moved"],
                "a snooze until the next push outlasts its pull request's absence for 30 days")
        #expect(pruned["pinned-moved"] == UpNextMarks.Mark(isPinned: true), "a pinned one keeps only its pin once its snooze is over")
    }

    /// From the code review's second look: the 30 days count from when the pull request was last listed.
    @Test func aSnoozeUntilTheNextPushLastsThirtyDaysFromWhenItsPullRequestWasLastListed() {
        let pullRequest = Self.pr("snoozed", head: "h1")
        var marks = UpNextMarks()
        marks.snooze(pullRequest, .nextPush, now: Self.day(-31))

        let listedYesterday = marks.pruned(listed: ["snoozed": pullRequest], now: Self.day(-1))

        #expect(listedYesterday.pruned(listed: [:], now: Self.now)["snoozed"].snoozedAtHead == "h1", "listed yesterday")
        #expect(listedYesterday.pruned(listed: [:], now: Self.day(29.5))["snoozed"].snoozedAtHead == nil, "unlisted for 30 days")
        #expect(marks.pruned(listed: ["snoozed": pullRequest], now: Self.day(-30.5)) == marks, "moved at most once a day")

        var pinned = marks
        pinned.pin("snoozed", true)
        var unpinned = pinned.pruned(listed: ["snoozed": pullRequest], now: Self.day(-1))
        unpinned.pin("snoozed", false)
        #expect(unpinned.pruned(listed: [:], now: Self.now)["snoozed"].snoozedAtHead == "h1", "while pinned too")
    }

    /// From the code review: replies are read only after the first refresh, which used to drop their snoozes.
    @Test func aRepliesSnoozeUntilTheNextPushOutlastsARelaunch() async throws {
        let files = MemoryFiles()
        let account = AccountID(host: "github.com", login: Self.viewer)
        let outside = Self.pr("outside", author: "octo-two", number: 3, head: "h1")
        let inbox = Self.inbox()
        let threads = [Self.thread("t3", "comment", number: 3)]
        let first = InboxStore(account: account, files: files) { InboxResult(inbox: inbox, cost: 4, remaining: 4_990) } lookUp: { _ in [outside] }
        await first.refresh()
        await first.takeNotifications(threads)
        first.snooze(["outside"], .nextPush)
        await first.savingMarks?.value
        #expect(first.upNext.snoozed.map(\.id) == ["outside"])

        let relaunched = InboxStore(account: account, files: files) { InboxResult(inbox: inbox, cost: 4, remaining: 4_990) } lookUp: { _ in [outside] }
        await relaunched.refresh()
        await relaunched.savingMarks?.value
        await relaunched.takeNotifications(threads)

        #expect(relaunched.upNext.snoozed.map(\.id) == ["outside"], "nothing was pushed")
    }

    /// From the code review: each pull request goes in the first group that fits, the viewer's own too.
    @Test func theViewersOwnPullRequestWithAReplyGoesUnderRepliesUnlessReadyOrBlocked() {
        let waiting = Self.pr("waiting", number: 2, decision: .reviewRequired, state: .blocked, updated: -1)
        let draft = Self.pr("draft", number: 3, draft: true, state: .draft, updated: -2)
        let blocked = Self.pr("blocked", number: 4, checks: .failure, state: .unstable, updated: -3)
        let replies = [
            Self.thread("t2", "mention", number: 2, updated: -1), Self.thread("t3", "comment", number: 3, updated: -2),
            Self.thread("t4", "mention", number: 4),
        ]

        let upNext = Self.rank(Self.inbox(authored: [waiting, draft, blocked]), replies: replies)

        #expect(Self.groups(upNext) == [.blocked: ["blocked"], .replies: ["waiting", "draft"]])
        #expect(upNext.sections.first { $0.group == .replies }?.items.map(\.reasons) == [[.mentioned], [.newComments]])
        #expect(upNext.waitingOnViewer == 3)
    }

    /// From the code review: a look-up still running when a refresh reads everything again mustn't replace what the
    /// refresh found, such as bring back a pull request merged since.
    @Test func anOlderLookUpDoesntReplaceANewerOne() async throws {
        let held = HeldLookUps()
        let inbox = Self.inbox()
        let store = InboxStore(account: AccountID(host: "github.com", login: Self.viewer), files: MemoryFiles()) {
            InboxResult(inbox: inbox, cost: 4, remaining: 4_990)
        } lookUp: { try await held.lookUp($0) }
        await store.refresh()
        let first = Task { await store.takeNotifications([Self.thread("t3", "comment", number: 3)]) }
        await Self.wait { held.asked.count == 1 }
        held.answer(0, [Self.pr("merged-since", author: "octo-two", number: 3)])
        await first.value
        #expect(store.others.map(\.id) == ["merged-since"])

        let threads = [Self.thread("t3", "comment", number: 3), Self.thread("t4", "mention", number: 4)]
        let older = Task { await store.takeNotifications(threads) }
        await Self.wait { held.asked.count == 2 }
        let refresh = Task { await store.refresh() }
        await Self.wait { held.asked.count == 3 }
        #expect(held.asked == [[3], [4], [3, 4]])
        var later = Self.pr("later", author: "octo-two", number: 4)
        later.title = "read by the refresh"
        held.answer(2, [later])
        await refresh.value
        later.title = "read before the refresh"
        held.answer(1, [later])
        await older.value

        #expect(store.others.map(\.title) == ["read by the refresh"])
    }

    /// From step 2's review: the Agents filter lasts while its list has coding agents' pull requests, so it never comes
    /// back by itself with the next one, and each list has its own.
    @Test func theAgentsFilterLastsWhileItsListHasAgentsPullRequests() async throws {
        var agent = Self.pr("agent", author: "copilot-swe-agent", number: 2, events: [])
        agent.authorIsBot = true
        let person = Self.pr("person", author: "octo-two", number: 3, events: [])
        let inboxes = Mutex([Self.inbox(requested: [agent, person], mentioned: [person]), Self.inbox(requested: [person], mentioned: [person])])
        let store = InboxStore(account: AccountID(host: "github.com", login: Self.viewer), files: MemoryFiles()) {
            InboxResult(inbox: inboxes.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] }, cost: 4, remaining: 4_990)
        }
        await store.refresh()

        store.setAgentsOnly(.section(.reviewRequested), true)
        store.setAgentsOnly(.section(.mentioned), true)
        store.setAgentsOnly(.upNext, true)
        #expect(store.agentsOnly == [.section(.reviewRequested), .upNext], "not for a list without agents' pull requests")

        store.snooze(["agent"], .day)
        #expect(store.agentsOnly == [.section(.reviewRequested)], "Up Next's last one was snoozed")

        await store.refresh()
        #expect(store.agentsOnly.isEmpty, "the section's last one left")
    }

    /// From step 2's review: a pull request chosen elsewhere, such as from ⌘K, shows even where the filter would hide it.
    @Test func choosingAPullRequestTheAgentsFilterHidesTurnsItOff() async throws {
        var agent = Self.pr("agent", author: "copilot-swe-agent", number: 2, events: [])
        agent.authorIsBot = true
        let person = Self.pr("person", author: "octo-two", number: 3, events: [])
        let inbox = Self.inbox(requested: [agent, person])
        let store = InboxStore(account: AccountID(host: "github.com", login: Self.viewer), files: MemoryFiles()) {
            InboxResult(inbox: inbox, cost: 4, remaining: 4_990)
        }
        await store.refresh()
        store.setAgentsOnly(.section(.reviewRequested), true)

        store.reveal("agent", in: .section(.reviewRequested))
        #expect(store.agentsOnly == [.section(.reviewRequested)])
        store.reveal("person", in: .section(.reviewRequested))
        #expect(store.agentsOnly.isEmpty)
    }

    /// From the review's second look: turning the filter on drops a selection it hides, which would otherwise read as
    /// a new choice the next time the list appears, and turn the filter off.
    @Test func turningTheAgentsFilterOnDropsASelectionItHides() async throws {
        var agent = Self.pr("agent", author: "copilot-swe-agent", number: 2, events: [])
        agent.authorIsBot = true
        let person = Self.pr("person", author: "octo-two", number: 3, events: [])
        let inbox = Self.inbox(requested: [agent, person])
        let store = InboxStore(account: AccountID(host: "github.com", login: Self.viewer), files: MemoryFiles()) {
            InboxResult(inbox: inbox, cost: 4, remaining: 4_990)
        }
        await store.refresh()

        #expect(store.setAgentsOnly(.section(.reviewRequested), true, keeping: "agent") == "agent")
        #expect(store.setAgentsOnly(.section(.reviewRequested), true, keeping: "person") == nil)
        #expect(store.setAgentsOnly(.section(.reviewRequested), false, keeping: "person") == "person")
        #expect(store.setAgentsOnly(.section(.mentioned), true, keeping: "person") == "person", "no filter, nothing hidden")
    }

    static func wait(until condition: () -> Bool) async {
        var tries = 0
        while !condition(), tries < 2_000 {
            tries += 1
            try? await Task.sleep(for: .milliseconds(1))
        }
    }

    @Test func marksAreKeptPerAccount() async throws {
        let files = MemoryFiles()
        let account = AccountID(host: "github.com", login: Self.viewer)
        let inbox = Self.inbox()
        let store = InboxStore(account: account, files: files) { InboxResult(inbox: inbox, cost: 4, remaining: 4_990) }

        store.pin(["PR_1"], true)
        await store.savingMarks?.value

        #expect(InboxStore(account: account, files: files) { throw CancellationError() }.marks["PR_1"].isPinned)
        #expect(!InboxStore(account: AccountID(host: "github.com", login: "octo-two"), files: files) { throw CancellationError() }.marks["PR_1"].isPinned)
    }

    @Test func repliedToPullRequestsOutsideTheSectionsAreLookedUpOncePerRefresh() async throws {
        let inSection = Self.pr("in-section", author: "octo-two", number: 2)
        let outside = Self.pr("outside", author: "octo-two", number: 3)
        let asked = Mutex<[[Int]]>([])
        let inbox = Self.inbox(mentioned: [inSection])
        let store = InboxStore(account: AccountID(host: "github.com", login: Self.viewer), files: MemoryFiles()) {
            InboxResult(inbox: inbox, cost: 4, remaining: 4_990)
        } lookUp: { references in
            asked.withLock { $0.append(references.map(\.number).sorted()) }
            return references.contains { $0.number == 3 } ? [outside] : []
        }
        await store.refresh()
        let threads = [Self.thread("t2", "mention", number: 2), Self.thread("t3", "comment", number: 3), Self.thread("t4", "mention", number: 4)]

        await store.takeNotifications(threads)
        await store.takeNotifications(threads)
        #expect(asked.withLock { $0 } == [[3, 4]], "once, and not for one a section lists")
        #expect(store.others.map(\.id) == ["outside"], "the closed one comes back as nothing")
        #expect(Self.groups(store.upNext)[.replies]?.sorted() == ["in-section", "outside"])

        await store.refresh()
        #expect(asked.withLock { $0 } == [[3, 4], [3, 4]], "again after a refresh, as they may have closed")
    }
}

/// Answers each look-up when a test says, so look-ups can overlap.
final class HeldLookUps: Sendable {
    private let calls = Mutex<[(numbers: [Int], continuation: CheckedContinuation<[PullRequestSummary], any Error>?)]>([])

    func lookUp(_ references: [PullRequestReference]) async throws -> [PullRequestSummary] {
        try await withCheckedThrowingContinuation { continuation in
            calls.withLock { $0.append((references.map(\.number).sorted(), continuation)) }
        }
    }

    /// Each look-up's pull request numbers, in the order they were asked.
    var asked: [[Int]] {
        calls.withLock { $0.map(\.numbers) }
    }

    func answer(_ call: Int, _ pullRequests: [PullRequestSummary]) {
        let continuation = calls.withLock { calls in
            defer { calls[call].continuation = nil }
            return calls[call].continuation
        }
        continuation?.resume(returning: pullRequests)
    }
}
