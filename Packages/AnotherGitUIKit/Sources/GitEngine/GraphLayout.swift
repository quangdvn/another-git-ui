/// How to draw one commit's row of the graph. Columns count from 0 on the left; column `GraphLayout.maxLanes`
/// is the overflow column, which every lane from there on shares.
public struct GraphRow: Sendable, Equatable {
    /// The column of the commit's dot.
    public var lane: Int
    /// Columns that enter the dot from the top edge: the commit's children.
    public var incoming: [Int]
    /// Columns that leave the dot through the bottom edge: the commit's parents, first parent first.
    public var outgoing: [Int]
    /// Columns that pass straight through the row.
    public var passing: [Int]

    public init(lane: Int, incoming: [Int] = [], outgoing: [Int] = [], passing: [Int] = []) {
        self.lane = lane
        self.incoming = incoming
        self.outgoing = outgoing
        self.passing = passing
    }

    /// The number of columns the row draws.
    public var width: Int {
        ([lane] + incoming + outgoing + passing).max().map { $0 + 1 } ?? 1
    }

    /// The row of the working changes (M7), drawn right above this one, HEAD's: in HEAD's column when no line comes
    /// down into HEAD, else in the first column no line crosses. Its line runs down into HEAD's dot, and the lines
    /// that enter HEAD's row pass through it.
    public func workingRowAbove(maxLanes: Int = GraphLayout.defaultMaxLanes) -> GraphRow {
        var crossing: [Int] = []
        for column in incoming + passing where !crossing.contains(column) {
            crossing.append(column)
        }
        let column = crossing.contains(lane) ? min((0...).first { !crossing.contains($0) } ?? 0, maxLanes) : lane
        // The overflow column's shared line goes on through.
        return GraphRow(lane: column, outgoing: [column], passing: crossing.filter { $0 != column || column == maxLanes })
    }
}

/// Lays out commits in topological order into lanes, one page at a time.
/// Each lane remembers the commit it expects next. A commit takes the leftmost lane that expects it, or else a free lane
/// (it's a branch tip). Its first parent keeps that lane, so a branch's line rejoins its base where it forked; any other
/// parent goes to a lane that already expects it, or else to the lowest free lane.
public struct GraphLayout: Sendable {
    /// Lanes from this one on share the overflow column. Histories whose branches fork from old commits keep many lanes
    /// open at once: git/git has 100–280.
    public let maxLanes: Int
    private var lanes: [String?] = []

    public static let defaultMaxLanes = 12

    public init(maxLanes: Int = GraphLayout.defaultMaxLanes) {
        self.maxLanes = maxLanes
    }

    /// The rows for the next commits, continuing from the ones added before.
    public mutating func add(_ commits: [Commit]) -> [GraphRow] {
        commits.map { add($0) }
    }

    /// The same, off the caller's actor: a page of a wide history takes tens of milliseconds.
    @concurrent
    public static func add(_ commits: [Commit], to layout: GraphLayout) async -> (rows: [GraphRow], layout: GraphLayout) {
        var layout = layout
        let rows = layout.add(commits)
        return (rows, layout)
    }

    private mutating func add(_ commit: Commit) -> GraphRow {
        var incoming: [Int] = []
        // Already in columns: a history can have hundreds of open lanes.
        var passing: [Int] = []
        var passesOverflow = false
        for (index, expected) in lanes.enumerated() {
            guard let expected else { continue }
            if expected == commit.id {
                incoming.append(index)
            } else if index < maxLanes {
                passing.append(index)
            } else {
                passesOverflow = true
            }
        }
        if passesOverflow {
            passing.append(maxLanes)
        }
        let lane = incoming.first ?? freeLane()
        for index in incoming {
            lanes[index] = nil
        }
        var outgoing: [Int] = []
        var parents: [String] = []
        for parent in commit.parents where !parents.contains(parent) {
            parents.append(parent)
        }
        for (position, parent) in parents.enumerated() {
            if position == 0 {
                set(lane, to: parent)
                outgoing.append(lane)
            } else if let existing = lanes.firstIndex(of: parent) {
                outgoing.append(existing)
            } else {
                let free = freeLane()
                set(free, to: parent)
                outgoing.append(free)
            }
        }
        while lanes.last == .some(nil) {
            lanes.removeLast()
        }
        return GraphRow(lane: column(lane), incoming: columns(incoming), outgoing: columns(outgoing), passing: passing)
    }

    private func column(_ lane: Int) -> Int {
        min(lane, maxLanes)
    }

    private func columns(_ lanes: [Int]) -> [Int] {
        var result: [Int] = []
        for lane in lanes where !result.contains(column(lane)) {
            result.append(column(lane))
        }
        return result
    }

    private func freeLane() -> Int {
        lanes.firstIndex(of: nil) ?? lanes.count
    }

    private mutating func set(_ lane: Int, to commit: String) {
        while lanes.count <= lane {
            lanes.append(nil)
        }
        lanes[lane] = commit
    }
}
