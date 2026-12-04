import Foundation
import GitHubAPI

/// Who opened a pull request when it wasn't a person (M9): a coding agent, by name, or another app.
public enum PullRequestAgent: Sendable, Hashable {
    /// A coding agent, such as "Copilot".
    case agent(String)
    /// Any other app, such as Dependabot or Renovate.
    case bot

    /// Coding agents by their app's login, as GraphQL gives it (checked 2026-12-04), and the names they go by. GraphQL
    /// gives every app the type `Bot`, dependency bots too, so only these count as agents.
    public static let agentNames: [String: String] = [
        "copilot-swe-agent": "Copilot",
        "claude": "Claude",
        "devin-ai-integration": "Devin",
        "cursor": "Cursor",
        "google-labs-jules": "Jules",
        "chatgpt-codex-connector": "Codex",
    ]

    public var name: String {
        switch self {
        case .agent(let name): name
        case .bot: "Bot"
        }
    }

    public var isAgent: Bool {
        if case .agent = self { true } else { false }
    }
}

extension PullRequestSummary {
    /// The coding agent or app that opened it; nil for a person. The login alone isn't enough, as a person can be called
    /// "claude". An agent working under a person's account, such as Claude Code on a laptop, looks like that person.
    public var agent: PullRequestAgent? {
        guard authorIsBot == true, let author else { return nil }
        return PullRequestAgent.agentNames[author.lowercased()].map(PullRequestAgent.agent) ?? .bot
    }

    /// A coding agent's pull request opened more than a day ago, and neither approved nor sent back.
    public func isAgentsWaitingOverADay(now: Date = .now) -> Bool {
        guard agent?.isAgent == true, let createdAt, now.timeIntervalSince(createdAt) > 86_400 else { return false }
        return effectiveReviewDecision != .approved && effectiveReviewDecision != .changesRequested
    }
}

/// What the Agents chip says about a list (M9): its coding agents' pull requests, and how many of them have waited more
/// than a day.
public struct AgentsSummary: Sendable, Equatable {
    public var count: Int
    public var waitingOverADay: Int

    public init(count: Int, waitingOverADay: Int) {
        self.count = count
        self.waitingOverADay = waitingOverADay
    }

    public init(_ pullRequests: [PullRequestSummary], now: Date = .now) {
        let agents = pullRequests.filter { $0.agent?.isAgent == true }
        count = agents.count
        waitingOverADay = agents.filter { $0.isAgentsWaitingOverADay(now: now) }.count
    }
}

/// One of the inbox's lists: Up Next or a section (M9).
public enum InboxList: Hashable, Sendable {
    case upNext
    case section(InboxSection)
}

extension UpNext {
    /// Only the pull requests that pass, without the groups left empty.
    public func keeping(_ isIncluded: (Item) -> Bool) -> UpNext {
        UpNext(
            sections: sections.compactMap { section in
                let items = section.items.filter(isIncluded)
                return items.isEmpty ? nil : Section(group: section.group, items: items)
            },
            snoozed: snoozed.filter(isIncluded)
        )
    }
}
