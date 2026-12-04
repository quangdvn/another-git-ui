import Foundation
import GitEngine

/// A row of a timeline (M8): one person, or everyone past the busiest together.
public struct TimelineRow: Sendable, Equatable, Identifiable {
    /// The person's lowercased email, which can be empty; NUL, which no email holds, for the row of everyone else.
    public var id: String
    public var title: String
    public var commits: Int

    public init(id: String, title: String, commits: Int) {
        self.id = id
        self.title = title
        self.commits = commits
    }

    static let othersID = "\0"

    public var isOthers: Bool { id == Self.othersID }
}

/// How a timeline lays its commits out (M8): a row per person, the busiest first. Past `maxRows`, everyone else
/// shares the last row, so a repository with hundreds of authors still fits.
public struct TimelineLayout: Sendable, Equatable {
    public static let maxRows = 12
    public let rows: [TimelineRow]
    /// Each shown person's row, from 0 at the top; everyone else is on the last.
    private let indices: [String: Int]

    public init(_ commits: [TimelineCommit], maxRows: Int = Self.maxRows) {
        var people: [String: TimelineRow] = [:]
        var names: [String: String] = [:]
        for commit in commits {
            let key = commit.authorEmail.lowercased()
            people[key, default: TimelineRow(id: key, title: commit.authorName, commits: 0)].commits += 1
            names[key] = names[key] ?? commit.authorEmail
        }
        let sorted = people.values.sorted {
            if $0.commits != $1.commits {
                return $0.commits > $1.commits
            }
            let order = $0.title.localizedCaseInsensitiveCompare($1.title)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        var rows = sorted.count > maxRows ? Array(sorted.prefix(maxRows - 1)) : sorted
        let rest = sorted.dropFirst(rows.count)
        // Two people who share a name get their email added, so each keeps a row of their own.
        let counts = Dictionary(grouping: rows, by: \.title).mapValues(\.count)
        rows = rows.map { row in
            guard counts[row.title, default: 0] > 1 else { return row }
            return TimelineRow(id: row.id, title: "\(row.title) <\(names[row.id] ?? row.id)>", commits: row.commits)
        }
        if !rest.isEmpty {
            rows.append(TimelineRow(id: TimelineRow.othersID, title: rest.count == 1 ? "1 other" : "\(rest.count) others", commits: rest.reduce(0) { $0 + $1.commits }))
        }
        self.rows = rows
        indices = Dictionary(uniqueKeysWithValues: rows.enumerated().filter { !$0.element.isOthers }.map { ($0.element.id, $0.offset) })
    }

    /// The row a commit is drawn on, from 0 at the top.
    public func rowIndex(of commit: TimelineCommit) -> Int {
        indices[commit.authorEmail.lowercased()] ?? max(rows.count - 1, 0)
    }

    /// The title of the row a commit is drawn on.
    public func row(of commit: TimelineCommit) -> String {
        rows.isEmpty ? commit.authorName : rows[rowIndex(of: commit)].title
    }

    /// The dates a chart spans, to the newest: from the oldest, unless the oldest 1% are far older than the rest. Those
    /// older than the 1st percentile by more than half its distance to the newest are left out, so a few stray author
    /// dates don't squeeze the rest into a sliver: git/git's newest 2,000 commits hold one from 2019 among 2025–26
    /// ones. A history without them keeps every commit, its first included (review). A span under a day widens to one.
    public static func span(of dates: [Date]) -> ClosedRange<Date> {
        let sorted = dates.sorted()
        guard let newest = sorted.last else { return Date.distantPast...Date.distantFuture }
        let percentile = sorted[sorted.count / 100]
        let floor = percentile.addingTimeInterval(-newest.timeIntervalSince(percentile) / 2)
        let start = sorted.first { $0 >= floor } ?? percentile
        return min(start, newest.addingTimeInterval(-86_400))...newest
    }

    /// A dot's area in square points. It grows with the square root of the lines changed, so a huge commit doesn't
    /// cover its neighbors.
    public static func dotArea(_ size: ChangeSize) -> Double {
        min(20 + Double(size.added + size.deleted).squareRoot() * 5, 500)
    }
}
