import Foundation
import GitHubAPI

/// Who started a review thread (M9): people, Copilot's code review, or another app.
public enum ThreadAuthor: Sendable, CaseIterable {
    case people, copilot, bots

    /// Copilot's code review comments as this app. Servers without its fields still name it.
    static let copilotReviewer = "copilot-pull-request-reviewer"
}

extension PullRequestDetail.ReviewThread {
    /// Its first comment's author's kind.
    public var startedBy: ThreadAuthor {
        guard let first = comments.first else { return .people }
        if first.isCopilotReview || first.authorIsBot && first.author == ThreadAuthor.copilotReviewer {
            return .copilot
        }
        return first.authorIsBot ? .bots : .people
    }

    /// A bot's thread that's resolved or outdated: done with, so it starts folded.
    public var isSettledBotThread: Bool {
        startedBy != .people && (isResolved || isOutdated)
    }

    /// How much Copilot thinks its thread matters.
    public var copilotSeverity: PullRequestDetail.CopilotSeverity? {
        startedBy == .copilot ? comments.first?.copilotSeverity : nil
    }
}

/// A pull request's review threads by who started them (M9): people's, then Copilot's, then other apps'. Each keeps
/// GitHub's order. A bot's resolved and outdated threads are kept apart, to show folded.
public struct ThreadGroup: Sendable, Equatable, Identifiable {
    public var author: ThreadAuthor
    public var threads: [PullRequestDetail.ReviewThread]
    /// Bots' resolved and outdated threads.
    public var settled: [PullRequestDetail.ReviewThread]

    public var id: ThreadAuthor { author }

    /// Only groups with threads, in `ThreadAuthor`'s order.
    public static func make(_ threads: [PullRequestDetail.ReviewThread]) -> [ThreadGroup] {
        ThreadAuthor.allCases.compactMap { author in
            let started = threads.filter { $0.startedBy == author }
            guard !started.isEmpty else { return nil }
            return ThreadGroup(
                author: author, threads: started.filter { !$0.isSettledBotThread }, settled: started.filter(\.isSettledBotThread)
            )
        }
    }
}
