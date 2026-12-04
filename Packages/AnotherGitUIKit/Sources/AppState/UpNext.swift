import Foundation
import GitHubAPI

/// Up Next (M9): the inbox's open pull requests, ranked by what's blocking someone. Each goes in the first group that
/// fits, with the reasons it's there.
public struct UpNext: Sendable, Equatable {
    public enum Group: String, Sendable, CaseIterable, Identifiable {
        case pinned, readyToMerge, blocked, needsReview, replies, waiting, drafts

        public var id: Self { self }

        public var title: String {
            switch self {
            case .pinned: "Pinned"
            case .readyToMerge: "Ready to merge"
            case .blocked: "Blocked"
            case .needsReview: "Needs your review"
            case .replies: "Replies for you"
            case .waiting: "Waiting for reviewers"
            case .drafts: "Drafts"
            }
        }

        /// Whether the pull requests wait on the viewer, which the sidebar counts.
        public var waitsOnViewer: Bool {
            switch self {
            case .readyToMerge, .blocked, .needsReview, .replies: true
            case .pinned, .waiting, .drafts: false
            }
        }
    }

    public enum Reason: Sendable, Hashable {
        case approved
        case noReviewRequired
        case checksPassed
        case checksFailing
        /// The base branch's name, when GitHub said it.
        case conflicts(base: String?)
        case behind(base: String?)
        case changesRequested
        case branchRule
        case requested(Date)
        case newCommitsSinceReview
        case mentioned
        case teamMentioned
        case newComments
        case waitingForMaintainer
        case waitingForReview
        case checksRunning
        case mergeabilityUnknown

        public func text(now: Date = .now) -> String {
            switch self {
            case .approved: "Approved"
            case .noReviewRequired: "No review required"
            case .checksPassed: "Checks passed"
            case .checksFailing: "Checks failing"
            case .conflicts(let base): "Conflicts with \(base ?? "its base")"
            case .behind(let base): "Behind \(base ?? "its base")"
            case .changesRequested: "Changes requested"
            case .branchRule: "Blocked by a branch rule"
            case .requested(let date): "Requested \(Date.AnchoredRelativeFormatStyle(anchor: date, presentation: .named).format(now))"
            case .newCommitsSinceReview: "New commits since your review"
            case .mentioned: "Mentions you"
            case .teamMentioned: "Mentions your team"
            case .newComments: "New comments where you commented"
            case .waitingForMaintainer: "Waiting for a maintainer"
            case .waitingForReview: "Waiting for a review"
            case .checksRunning: "Checks running"
            case .mergeabilityUnknown: "GitHub is still checking whether it can be merged"
            }
        }
    }

    public struct Item: Sendable, Equatable, Identifiable {
        public var pullRequest: PullRequestSummary
        /// The group it ranks in on its merits. A pinned one shows under Pinned, and keeps this.
        public var group: Group
        public var reasons: [Reason]
        public var isPinned: Bool

        public init(pullRequest: PullRequestSummary, group: Group, reasons: [Reason], isPinned: Bool) {
            self.pullRequest = pullRequest
            self.group = group
            self.reasons = reasons
            self.isPinned = isPinned
        }

        public var id: PullRequestSummary.ID { pullRequest.id }
    }

    public struct Section: Sendable, Equatable, Identifiable {
        public var group: Group
        public var items: [Item]

        public init(group: Group, items: [Item]) {
            self.group = group
            self.items = items
        }

        public var id: Group { group }
    }

    public var sections: [Section]
    /// Hidden until their snooze is over, newest activity first.
    public var snoozed: [Item]

    public init(sections: [Section], snoozed: [Item]) {
        self.sections = sections
        self.snoozed = snoozed
    }

    /// How many wait on the viewer: ready to merge, blocked, asking for their review, or replied to.
    public var waitingOnViewer: Int {
        sections.reduce(0) { count, section in count + section.items.filter { $0.group.waitsOnViewer }.count }
    }

    public static let empty = UpNext(sections: [], snoozed: [])
}

extension UpNext {
    /// Notification reasons that count as a reply for the viewer: a mention of them or their team, or comments where
    /// they commented. github.com gives a thread one reason, mention first.
    public static let replyReasons: Set<String> = ["mention", "team_mention", "comment"]

    /// Ranks the four sections' pull requests, then `others`: open pull requests replied to that aren't in a section.
    /// Others' pull requests that only assign or mention the viewer, with nothing unread, stay out.
    public static func rank(
        _ inbox: Inbox, others: [PullRequestSummary] = [], replies: [NotificationThread] = [], viewer: String,
        marks: UpNextMarks = UpNextMarks(), now: Date = .now
    ) -> UpNext {
        let requested = Set(inbox[.reviewRequested].pullRequests.map(\.id))
        var latestReply: [String: NotificationThread] = [:]
        for thread in replies where thread.unread && replyReasons.contains(thread.reason) {
            guard let key = thread.pullRequest?.key else { continue }
            if latestReply[key].map({ thread.updatedAt > $0.updatedAt }) ?? true {
                latestReply[key] = thread
            }
        }

        var seen = Set<PullRequestSummary.ID>()
        var ranked: [(item: Item, order: Double)] = []
        for pullRequest in InboxSection.allCases.flatMap({ inbox[$0].pullRequests }) + others where seen.insert(pullRequest.id).inserted {
            let isMine = pullRequest.author?.lowercased() == viewer.lowercased()
            let reply = latestReply[pullRequest.reference.key].map(Self.replied)
            let placed: (group: Group, reasons: [Reason], order: Double)?
            if isMine {
                // Replies for you comes before waiting and drafts.
                let own = mine(pullRequest)
                placed = own.group == .waiting || own.group == .drafts ? reply ?? own : own
            } else if requested.contains(pullRequest.id) {
                let asked = requestDate(pullRequest, viewer: viewer)
                var reasons: [Reason] = [.requested(asked)]
                if let review = pullRequest.viewerLatestReview, review.state != "PENDING", let reviewed = review.commit,
                   let head = pullRequest.headRefOid, reviewed != head {
                    reasons.append(.newCommitsSinceReview)
                }
                // Oldest request first.
                placed = (.needsReview, reasons, asked.timeIntervalSinceReferenceDate)
            } else {
                placed = reply
            }
            guard let placed else { continue }
            let item = Item(pullRequest: pullRequest, group: placed.group, reasons: placed.reasons, isPinned: marks[pullRequest.id].isPinned)
            ranked.append((item, placed.order))
        }

        let groupOrder = Dictionary(uniqueKeysWithValues: Group.allCases.enumerated().map { ($1, $0) })
        ranked.sort { a, b in
            let (groupA, groupB) = (groupOrder[a.item.group] ?? 0, groupOrder[b.item.group] ?? 0)
            return groupA != groupB ? groupA < groupB : a.order < b.order
        }
        var snoozed: [Item] = []
        var pinned: [Item] = []
        var byGroup: [Group: [Item]] = [:]
        for (item, _) in ranked {
            if marks[item.id].isSnoozed(item.pullRequest, at: now) {
                snoozed.append(item)
            } else if item.isPinned {
                pinned.append(item)
            } else {
                byGroup[item.group, default: []].append(item)
            }
        }
        var sections: [Section] = pinned.isEmpty ? [] : [Section(group: .pinned, items: pinned)]
        sections += Group.allCases.compactMap { group in byGroup[group].map { Section(group: group, items: $0) } }
        snoozed.sort { $0.pullRequest.updatedAt > $1.pullRequest.updatedAt }
        return UpNext(sections: sections, snoozed: snoozed)
    }

    /// Replies for you, with what the reply is, newest first.
    static func replied(_ thread: NotificationThread) -> (group: Group, reasons: [Reason], order: Double) {
        let reason: Reason = switch thread.reason {
        case "mention": .mentioned
        case "team_mention": .teamMentioned
        default: .newComments
        }
        return (.replies, [reason], -thread.updatedAt.timeIntervalSinceReferenceDate)
    }

    /// The viewer's own pull request: a draft, blocked, ready to merge, or waiting. Newest activity first.
    static func mine(_ pullRequest: PullRequestSummary) -> (group: Group, reasons: [Reason], order: Double) {
        let order = -pullRequest.updatedAt.timeIntervalSinceReferenceDate
        // GitHub's decision is nil wherever reviews aren't required, so the reviewers' say counts there.
        let decision = pullRequest.effectiveReviewDecision
        if pullRequest.isDraft {
            return (.drafts, [], order)
        }
        let checksFailing = pullRequest.checkState == .failure || pullRequest.checkState == .error
        var blockers: [Reason] = []
        if checksFailing {
            blockers.append(.checksFailing)
        }
        if pullRequest.mergeable == .conflicting || pullRequest.mergeState == .dirty {
            blockers.append(.conflicts(base: pullRequest.baseRefName))
        }
        if pullRequest.mergeState == .behind {
            blockers.append(.behind(base: pullRequest.baseRefName))
        }
        if decision == .changesRequested {
            blockers.append(.changesRequested)
        }
        let reviewDone = decision == .approved || decision == nil
        let checksDone = pullRequest.checkState == .success || pullRequest.checkState == nil
        // Approved and passing, yet blocked: a rule such as code owners or resolved conversations.
        if blockers.isEmpty, pullRequest.mergeState == .blocked, reviewDone, checksDone {
            blockers.append(.branchRule)
        }
        if !blockers.isEmpty {
            return (.blocked, blockers, order)
        }
        let canMerge = pullRequest.viewerPermission?.canMerge ?? false
        if canMerge, reviewDone, pullRequest.mergeState == .clean || pullRequest.mergeState == .hasHooks {
            var reasons: [Reason] = [decision == .approved ? .approved : .noReviewRequired]
            if pullRequest.checkState == .success {
                reasons.append(.checksPassed)
            }
            return (.readyToMerge, reasons, order)
        }
        var reasons: [Reason] = []
        if let permission = pullRequest.viewerPermission, !permission.canMerge {
            reasons.append(.waitingForMaintainer)
        } else if decision == .reviewRequired {
            reasons.append(.waitingForReview)
        }
        if pullRequest.checkState == .pending || pullRequest.checkState == .expected {
            reasons.append(.checksRunning)
        }
        if pullRequest.mergeState == .unknown {
            reasons.append(.mergeabilityUnknown)
        }
        return (.waiting, reasons, order)
    }

    /// When the viewer was asked: the latest request naming them, else the latest for a team, else the pull request's
    /// creation. Only the last few requests are read, so an older one falls back to the creation too.
    static func requestDate(_ pullRequest: PullRequestSummary, viewer: String) -> Date {
        let events = pullRequest.reviewRequestEvents ?? []
        let named = events.last { !$0.isTeam && $0.reviewer?.lowercased() == viewer.lowercased() }
        return (named ?? events.last { $0.isTeam })?.date ?? pullRequest.createdAt ?? pullRequest.updatedAt
    }
}

/// What the viewer marked on pull requests in Up Next, kept per account in `up-next.json`.
public struct UpNextMarks: Codable, Sendable, Equatable {
    public struct Mark: Codable, Sendable, Equatable {
        public var isPinned = false
        /// Hidden until then.
        public var snoozedUntil: Date?
        /// Hidden while this is still the head commit: until the next push.
        public var snoozedAtHead: String?
        /// For a snooze until the next push: when its pull request was last seen listed, or else snoozed. `pruned`
        /// keeps the snooze for `unlistedSnoozeLimit` after it.
        public var listedAt: Date?

        public init(isPinned: Bool = false, snoozedUntil: Date? = nil, snoozedAtHead: String? = nil, listedAt: Date? = nil) {
            self.isPinned = isPinned
            self.snoozedUntil = snoozedUntil
            self.snoozedAtHead = snoozedAtHead
            self.listedAt = listedAt
        }

        public func isSnoozed(_ pullRequest: PullRequestSummary, at now: Date) -> Bool {
            if let until = snoozedUntil, now < until {
                return true
            }
            if let head = snoozedAtHead {
                return pullRequest.headRefOid.map { $0 == head } ?? true
            }
            return false
        }
    }

    public enum Snooze: Sendable, CaseIterable {
        case day, week, nextPush
    }

    public var marks: [PullRequestSummary.ID: Mark]

    public init(marks: [PullRequestSummary.ID: Mark] = [:]) {
        self.marks = marks
    }

    public subscript(id: PullRequestSummary.ID) -> Mark {
        marks[id] ?? Mark()
    }

    public mutating func pin(_ pullRequest: PullRequestSummary.ID, _ isPinned: Bool) {
        update(pullRequest) { $0.isPinned = isPinned }
    }

    /// Until the next push needs the head commit; without it, nothing changes.
    public mutating func snooze(_ pullRequest: PullRequestSummary, _ snooze: Snooze, now: Date) {
        switch snooze {
        case .day, .week:
            let days = snooze == .day ? 1 : 7
            update(pullRequest.id) {
                $0.snoozedUntil = Calendar.current.date(byAdding: .day, value: days, to: now)
                $0.snoozedAtHead = nil
                $0.listedAt = nil
            }
        case .nextPush:
            guard let head = pullRequest.headRefOid else { return }
            update(pullRequest.id) {
                $0.snoozedUntil = nil
                $0.snoozedAtHead = head
                $0.listedAt = now
            }
        }
    }

    public mutating func unsnooze(_ pullRequest: PullRequestSummary.ID) {
        update(pullRequest) {
            $0.snoozedUntil = nil
            $0.snoozedAtHead = nil
            $0.listedAt = nil
        }
    }

    /// How long a snooze until the next push is kept after its pull request was last listed. It may be closed or merged,
    /// or only not read yet: a reply's pull request is read after the first refresh, and one can drop out of a section's
    /// newest 50 for a while.
    public static let unlistedSnoozeLimit: TimeInterval = 30 * 86_400

    /// Drops the marks that no longer do anything. Pins stay, and so do snoozes until a date that hasn't come. A snooze
    /// until the next push goes once its pull request is listed with another head commit, or after
    /// `unlistedSnoozeLimit` without being listed; while it's listed, its `listedAt` moves on, at most once a day so a
    /// refresh doesn't save the marks each time.
    public func pruned(listed: [PullRequestSummary.ID: PullRequestSummary], now: Date) -> UpNextMarks {
        var kept: [PullRequestSummary.ID: Mark] = [:]
        for (id, mark) in marks {
            var mark = mark
            var keepsSnooze = false
            if let until = mark.snoozedUntil {
                keepsSnooze = now < until
            } else if mark.snoozedAtHead != nil {
                if let pullRequest = listed[id] {
                    keepsSnooze = mark.isSnoozed(pullRequest, at: now)
                    // A pinned one too, so it doesn't go as soon as it's unpinned.
                    if keepsSnooze, mark.listedAt.map({ now.timeIntervalSince($0) >= 86_400 }) ?? true {
                        mark.listedAt = now
                    }
                } else {
                    keepsSnooze = mark.listedAt.map { now.timeIntervalSince($0) < Self.unlistedSnoozeLimit } ?? false
                }
            }
            if keepsSnooze {
                kept[id] = mark
            } else if mark.isPinned {
                kept[id] = Mark(isPinned: true)
            }
        }
        return UpNextMarks(marks: kept)
    }

    private mutating func update(_ id: PullRequestSummary.ID, _ change: (inout Mark) -> Void) {
        var mark = self[id]
        change(&mark)
        marks[id] = mark == Mark() ? nil : mark
    }
}
