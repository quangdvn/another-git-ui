import Foundation
import GitEngine
import GitHubAPI
import Testing
@testable import AppState

/// What the App Intents in the app target call.
@MainActor
@Suite struct ShortcutsTests {
    @Test func linksRoundTripAndPullRequestsHaveOne() throws {
        for link in [DeepLink.pullRequest(owner: "octo-org", name: "my.app", number: 12), .repository(path: "/Users/octo/src/app two")] {
            #expect(DeepLink(url: link.url) == link)
        }
        #expect(DeepLink.pullRequest(owner: "octo-org", name: "app", number: 12).url.absoluteString == "another-git-ui://pr/octo-org/app/12")
        let pullRequest = CommandPaletteTests.pullRequest("PR_12", "Tidy", repository: "octo-org/app", number: 12)
        #expect(DeepLink(pullRequest: pullRequest) == .pullRequest(owner: "octo-org", name: "app", number: 12))
    }

    @Test func pullRequestsAreFoundByWhatTheySay() async throws {
        let inbox = Inbox(sections: [
            .reviewRequested: .init(totalCount: 2, pullRequests: [
                CommandPaletteTests.pullRequest("PR_1", "Draw the commit graph", repository: "octo-org/app", number: 1),
                CommandPaletteTests.pullRequest("PR_2", "Fix the parser", repository: "octo-org/web", number: 12),
            ]),
            .mentioned: .init(totalCount: 1, pullRequests: [CommandPaletteTests.pullRequest("PR_3", "Graph colors", repository: "octo-org/app", number: 3)]),
        ], fetchedAt: Date(timeIntervalSince1970: 1_000))
        let (model, _, _) = try await DeepLinkTests().makeModel(#function, inbox: inbox) { HTTPURLResponse.reply(500, to: $0) }

        #expect(model.pullRequests(matching: "graph").map(\.id) == ["PR_3", "PR_1"])
        #expect(model.pullRequests(matching: "web 12").map(\.id) == ["PR_2"])
        #expect(model.pullRequests(matching: "").map(\.id) == ["PR_1", "PR_2", "PR_3"])
    }

    @Test func showingReviewRequestsSelectsTheSectionWithAFreshCount() async throws {
        let (model, _, transport) = try await DeepLinkTests().makeModel(#function) {
            HTTPURLResponse.reply(200, #"{"data":{"search":{"issueCount":3,"nodes":[]},"rateLimit":{"cost":1,"remaining":4999}}}"#, to: $0)
        }
        var windowOpened = 0
        model.openMainWindow = { windowOpened += 1 }
        model.navigation.sidebar = .setup

        #expect(await model.showReviewRequests() == 3)

        #expect(model.navigation.sidebar == .inbox(.reviewRequested))
        #expect(windowOpened == 1)
        #expect(transport.requests.count == InboxSection.allCases.count)
    }

    @Test func withoutAnAccountThereAreNoReviewRequestsToCount() async throws {
        let (model, _, _) = try await DeepLinkTests().makeModel(#function, signedIn: false) { HTTPURLResponse.reply(500, to: $0) }
        #expect(await model.showReviewRequests() == nil)
        #expect(model.navigation.sidebar == .inbox(.reviewRequested))
    }
}
