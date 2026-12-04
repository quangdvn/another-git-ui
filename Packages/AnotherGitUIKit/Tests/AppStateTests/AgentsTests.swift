import Foundation
import GitHubAPI
import Testing
@testable import AppState

/// M9 step 2: coding agents' pull requests, named, and the Agents chip's count.
@Suite struct AgentsTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func pr(_ id: String, author: String?, bot: Bool?, hoursOld: Double = 1, decision: PullRequestSummary.ReviewDecision? = nil) -> PullRequestSummary {
        PullRequestSummary(
            id: id, number: 1, title: id, url: URL(string: "https://github.com/o/r/pull/1")!, isDraft: false, updatedAt: now,
            repository: "o/r", author: author, authorAvatarURL: nil, reviewDecision: decision, checkState: nil, additions: 1,
            deletions: 1, commentCount: 0, createdAt: now.addingTimeInterval(-hoursOld * 3_600), authorIsBot: bot
        )
    }

    @Test(arguments: [
        ("copilot-swe-agent", true, PullRequestAgent.agent("Copilot")),
        ("Claude", true, .agent("Claude")),
        ("devin-ai-integration", true, .agent("Devin")),
        ("google-labs-jules", true, .agent("Jules")),
        ("chatgpt-codex-connector", true, .agent("Codex")),
        ("dependabot", true, .bot),
        ("renovate", true, .bot),
    ] as [(String, Bool, PullRequestAgent)])
    func appsAreNamedWhenTheyreCodingAgents(_ login: String, _ isBot: Bool, _ agent: PullRequestAgent) {
        #expect(Self.pr("PR", author: login, bot: isBot).agent == agent)
    }

    @Test func peopleArentAgentsWhateverTheirLogin() {
        #expect(Self.pr("person", author: "claude", bot: false).agent == nil)
        #expect(Self.pr("saved-before", author: "copilot-swe-agent", bot: nil).agent == nil, "a snapshot from before M9 waits for a refresh")
        #expect(Self.pr("ghost", author: nil, bot: true).agent == nil)
    }

    @Test func theChipCountsAgentsPullRequestsAndThoseWaitingOverADay() {
        let pullRequests = [
            Self.pr("waiting", author: "copilot-swe-agent", bot: true, hoursOld: 30, decision: .reviewRequired),
            Self.pr("no-decision", author: "claude", bot: true, hoursOld: 50),
            Self.pr("approved", author: "copilot-swe-agent", bot: true, hoursOld: 30, decision: .approved),
            Self.pr("sent-back", author: "cursor", bot: true, hoursOld: 30, decision: .changesRequested),
            Self.pr("new", author: "copilot-swe-agent", bot: true, hoursOld: 2),
            Self.pr("dependabot", author: "dependabot", bot: true, hoursOld: 100),
            Self.pr("person", author: "octo", bot: false, hoursOld: 100),
        ]

        let summary = AgentsSummary(pullRequests, now: Self.now)

        #expect(summary == AgentsSummary(count: 5, waitingOverADay: 2), "other apps and people aren't agents")
    }

    /// From the code review: GitHub's decision is nil wherever reviews aren't required, approved or not.
    @Test func anAgentsPullRequestReviewedWhereReviewsArentRequiredIsntWaiting() {
        var approved = Self.pr("approved", author: "copilot-swe-agent", bot: true, hoursOld: 30)
        approved.reviewersVerdict = .approved
        var sentBack = Self.pr("sent-back", author: "copilot-swe-agent", bot: true, hoursOld: 30)
        sentBack.reviewersVerdict = .changesRequested

        #expect(AgentsSummary([approved, sentBack], now: Self.now) == AgentsSummary(count: 2, waitingOverADay: 0))
    }

    @Test func upNextKeepsOnlyWhatPassesAndDropsEmptyGroups() {
        let agent = UpNext.Item(pullRequest: Self.pr("agent", author: "claude", bot: true), group: .needsReview, reasons: [], isPinned: false)
        let person = UpNext.Item(pullRequest: Self.pr("person", author: "octo", bot: false), group: .blocked, reasons: [], isPinned: false)
        let upNext = UpNext(sections: [.init(group: .blocked, items: [person]), .init(group: .needsReview, items: [agent, person])], snoozed: [person])

        let kept = upNext.keeping { $0.pullRequest.agent?.isAgent == true }

        #expect(kept == UpNext(sections: [.init(group: .needsReview, items: [agent])], snoozed: []))
    }
}
