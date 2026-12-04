import Foundation
@testable import GitHubAPI
import Testing
@testable import AppState

/// M9 step 5: review threads by who started them.
@Suite struct ThreadGroupTests {
    static func thread(
        _ id: String, by author: String, bot: Bool = false, copilot: Bool = false, resolved: Bool = false, outdated: Bool = false
    ) -> PullRequestDetail.ReviewThread {
        PullRequestDetail.ReviewThread(
            id: id, path: "a.swift", line: 1, startLine: nil, side: "RIGHT", isResolved: resolved, isOutdated: outdated,
            viewerCanResolve: true, viewerCanReply: true,
            comments: [
                .init(id: "\(id)-1", author: author, authorAvatarURL: nil, body: "b", bodyHTML: "", createdAt: .now,
                      authorIsBot: bot, isCopilotReview: copilot, copilotSeverity: copilot ? .medium : nil),
                .init(id: "\(id)-2", author: "octo", authorAvatarURL: nil, body: "reply", bodyHTML: "", createdAt: .now),
            ]
        )
    }

    @Test func threadsGoByTheirFirstCommentsAuthorWithBotsSettledThreadsApart() {
        let threads = [
            Self.thread("bot-old", by: "dependabot", bot: true, outdated: true),
            Self.thread("person", by: "octo-one"),
            Self.thread("copilot", by: "copilot-pull-request-reviewer", bot: true, copilot: true),
            Self.thread("person-resolved", by: "octo-two", resolved: true),
            Self.thread("copilot-resolved", by: "copilot-pull-request-reviewer", bot: true, copilot: true, resolved: true),
            Self.thread("bot", by: "sonarcloud", bot: true),
        ]

        let groups = ThreadGroup.make(threads)

        #expect(groups.map(\.author) == [.people, .copilot, .bots])
        #expect(groups[0].threads.map(\.id) == ["person", "person-resolved"], "people's threads never fold")
        #expect(groups[0].settled.isEmpty)
        #expect(groups[1].threads.map(\.id) == ["copilot"])
        #expect(groups[1].settled.map(\.id) == ["copilot-resolved"])
        #expect(groups[2].threads.map(\.id) == ["bot"])
        #expect(groups[2].settled.map(\.id) == ["bot-old"])
        #expect(threads[2].copilotSeverity == .medium)
        #expect(threads[1].copilotSeverity == nil)
    }

    /// A server without Copilot's fields still names its reviewer; only an app can have that name.
    @Test func copilotIsKnownByItsAppWhereTheServerHasNoMarks() {
        #expect(Self.thread("t", by: "copilot-pull-request-reviewer", bot: true).startedBy == .copilot)
        #expect(Self.thread("t", by: "copilot-pull-request-reviewer").startedBy == .people)
        #expect(ThreadGroup.make([]).isEmpty)
    }
}
