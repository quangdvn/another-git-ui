import Foundation
import GitHubAPI

/// What Shortcuts, Spotlight and Siri use. The App Intents themselves are in the app target, which is where
/// Xcode extracts their metadata.
extension AppModel {
    /// Inbox pull requests for a Shortcuts picker or a spoken name, best match first, ranked like the command palette.
    public func pullRequests(matching query: String) -> [PullRequestSummary] {
        let candidates = inboxPullRequests.map { entry in
            let item = PaletteItem.pullRequest(entry.pullRequest, in: entry.section)
            return CommandPaletteStore.Candidate(item: item, title: FuzzyText(item.title), subtitle: FuzzyText(item.subtitle))
        }
        return CommandPaletteStore.rank(candidates, query: query, recents: []).compactMap { result in
            guard case .pullRequest(let pullRequest, _) = result.item.action else { return nil }
            return pullRequest
        }
    }

    /// Shows the Review requests section, refreshed, and returns how many there are; nil without an account.
    public func showReviewRequests() async -> Int? {
        navigation.sidebar = .inbox(.reviewRequested)
        openMainWindow?()
        guard let inbox else { return nil }
        await inbox.refresh()
        log.notice("intent: review requests shown count=\(inbox.inbox?[.reviewRequested].totalCount ?? 0, privacy: .public)")
        return inbox.inbox?[.reviewRequested].totalCount
    }
}
