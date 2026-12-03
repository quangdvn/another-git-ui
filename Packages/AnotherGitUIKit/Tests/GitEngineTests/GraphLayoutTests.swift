import Foundation
@testable import GitEngine
import Shell
import Testing

@Suite struct GraphLayoutTests {
    static func commit(_ id: String, _ parents: String...) -> Commit {
        Commit(id: id, parents: parents, authorName: "", authorEmail: "", authorDate: .distantPast, refs: [], subject: id)
    }

    static func rows(_ commits: [Commit]) -> [String: GraphRow] {
        var layout = GraphLayout()
        return Dictionary(uniqueKeysWithValues: zip(commits.map(\.id), layout.add(commits)))
    }

    /// Every edge runs unbroken from a commit to each parent: out of the commit's dot, straight through the rows
    /// in between, and into the parent's dot.
    static func expectConnected(_ commits: [Commit], _ rows: [GraphRow], sourceLocation: SourceLocation = #_sourceLocation) {
        let position = Dictionary(uniqueKeysWithValues: commits.enumerated().map { ($1.id, $0) })
        for (child, commit) in commits.enumerated() {
            for (index, parent) in commit.parents.enumerated() {
                guard let found = position[parent] else { continue }
                guard found > child else {
                    Issue.record("\(parent) comes before its child \(commit.id)", sourceLocation: sourceLocation)
                    continue
                }
                let lane = rows[child].outgoing[index]
                for row in (child + 1)..<found where !rows[row].passing.contains(lane) {
                    Issue.record("\(commit.id) → \(parent): lane \(lane) breaks at row \(row)", sourceLocation: sourceLocation)
                }
                #expect(rows[found].incoming.contains(lane), "\(commit.id) → \(parent) enters on lane \(lane)", sourceLocation: sourceLocation)
            }
        }
    }

    @Test func aLinearHistoryStaysInOneLane() {
        let rows = Self.rows([Self.commit("C", "B"), Self.commit("B", "A"), Self.commit("A")])

        #expect(rows["C"] == GraphRow(lane: 0, outgoing: [0]))
        #expect(rows["B"] == GraphRow(lane: 0, incoming: [0], outgoing: [0]))
        #expect(rows["A"] == GraphRow(lane: 0, incoming: [0]))
    }

    @Test func aMergedBranchTakesTheNextLaneAndRejoinsWhereItForked() {
        // M merges F, a branch from A, into B.
        let rows = Self.rows([Self.commit("M", "B", "F"), Self.commit("F", "A"), Self.commit("B", "A"), Self.commit("A")])

        #expect(rows["M"] == GraphRow(lane: 0, outgoing: [0, 1]))
        #expect(rows["F"] == GraphRow(lane: 1, incoming: [1], outgoing: [1], passing: [0]))
        #expect(rows["B"] == GraphRow(lane: 0, incoming: [0], outgoing: [0], passing: [1]))
        #expect(rows["A"] == GraphRow(lane: 0, incoming: [0, 1]))
    }

    @Test func anOctopusMergeOpensALanePerParent() {
        let rows = Self.rows([Self.commit("M", "A", "B", "C"), Self.commit("C", "O"), Self.commit("B", "O"), Self.commit("A", "O"), Self.commit("O")])

        #expect(rows["M"] == GraphRow(lane: 0, outgoing: [0, 1, 2]))
        #expect(rows["C"] == GraphRow(lane: 2, incoming: [2], outgoing: [2], passing: [0, 1]))
        #expect(rows["B"] == GraphRow(lane: 1, incoming: [1], outgoing: [1], passing: [0, 2]))
        #expect(rows["A"] == GraphRow(lane: 0, incoming: [0], outgoing: [0], passing: [1, 2]))
        #expect(rows["O"] == GraphRow(lane: 0, incoming: [0, 1, 2]))
    }

    @Test func aCrissCrossReusesTheLaneThatAlreadyWaitsForAParent() {
        // X merges B into A while Y merges A into B.
        let rows = Self.rows([Self.commit("X", "A", "B"), Self.commit("Y", "B", "A"), Self.commit("A", "O"), Self.commit("B", "O"), Self.commit("O")])

        #expect(rows["X"] == GraphRow(lane: 0, outgoing: [0, 1]))
        #expect(rows["Y"] == GraphRow(lane: 2, outgoing: [2, 0], passing: [0, 1]))
        #expect(rows["A"] == GraphRow(lane: 0, incoming: [0], outgoing: [0], passing: [1, 2]))
        #expect(rows["B"] == GraphRow(lane: 1, incoming: [1, 2], outgoing: [1], passing: [0]))
        #expect(rows["O"] == GraphRow(lane: 0, incoming: [0, 1]))
    }

    @Test func pagesContinueTheLayout() {
        let commits = [Self.commit("M", "B", "F"), Self.commit("F", "A"), Self.commit("B", "A"), Self.commit("A")]
        var whole = GraphLayout()
        var paged = GraphLayout()

        #expect(paged.add(Array(commits[..<2])) + paged.add(Array(commits[2...])) == whole.add(commits))
    }

    /// M7 step 4: the working changes sit in HEAD's column when HEAD is a branch's tip; when a newer commit's line
    /// comes down into HEAD, they take the first free column. Either way the lines into HEAD's row pass through them.
    @Test func theWorkingChangesTakeHeadsColumnOrTheFirstFreeOne() {
        let rows = Self.rows([Self.commit("O", "H"), Self.commit("T", "B"), Self.commit("H", "B"), Self.commit("B")])
        // T is a tip next to O's line; H has O above it.
        #expect(rows["T"]?.workingRowAbove() == GraphRow(lane: 1, outgoing: [1], passing: [0]))
        #expect(rows["H"]?.workingRowAbove() == GraphRow(lane: 2, outgoing: [2], passing: [0, 1]))
        #expect(rows["O"]?.workingRowAbove() == GraphRow(lane: 0, outgoing: [0]))
        // Every column taken up to the limit: the overflow column, whose line goes on through.
        let crowded = GraphRow(lane: 3, incoming: [3], outgoing: [3], passing: [0, 1, 2, 4])
        #expect(crowded.workingRowAbove(maxLanes: 5) == GraphRow(lane: 5, outgoing: [5], passing: [3, 0, 1, 2, 4]))
        let overflowing = GraphRow(lane: 2, incoming: [2], outgoing: [2], passing: [0, 1, 3, 4, 5])
        #expect(overflowing.workingRowAbove(maxLanes: 5).passing.contains(5))
    }

    @Test func lanesPastTheLimitShareTheOverflowColumn() {
        var layout = GraphLayout(maxLanes: 2)
        let rows = layout.add([
            Self.commit("M", "A", "B", "C", "D"), Self.commit("D", "O"), Self.commit("C", "O"),
            Self.commit("B", "O"), Self.commit("A", "O"), Self.commit("O"),
        ])

        // C and D (lanes 2 and 3) both draw in column 2.
        #expect(rows[0] == GraphRow(lane: 0, outgoing: [0, 1, 2]))
        #expect(rows[1] == GraphRow(lane: 2, incoming: [2], outgoing: [2], passing: [0, 1, 2]))
        #expect(rows[5] == GraphRow(lane: 0, incoming: [0, 1, 2]))
        #expect(rows.allSatisfy { $0.width <= 3 })
    }

    @Test func gitsOwnTopologicalOrderStaysConnected() async throws {
        let repo = try Fixture()
        try repo.commit("one", date: 1_700_000_000)
        try repo.git("switch", "-q", "-c", "feature")
        try repo.commit("feature one", date: 1_700_000_100)
        try repo.git("switch", "-q", "-c", "nested")
        try repo.commit("nested one", date: 1_700_000_150)
        try repo.git("switch", "-q", "feature")
        try repo.commit("feature two", date: 1_700_000_200)
        try repo.git("merge", "-q", "--no-ff", "-m", "merge nested", "nested", date: 1_700_000_250)
        try repo.git("switch", "-q", "main")
        try repo.commit("two", date: 1_700_000_300)
        try repo.git("merge", "-q", "--no-ff", "-m", "merge feature", "feature", date: 1_700_000_400)
        try repo.git("switch", "-q", "-c", "unmerged", "HEAD~1")
        try repo.commit("unmerged work", date: 1_700_000_500)
        let git = Git(runner: SubprocessRunner())

        let commits = try await git.log(try await git.inspect(repo.root))
        var layout = GraphLayout()
        let rows = layout.add(commits)

        #expect(commits.count == 8)
        Self.expectConnected(commits, rows)
    }

    /// Opt-in with the git/git clone from `GitEngineTests.firstPageOfALargeHistoryIsFast`: two pages stay connected
    /// (laid out without the overflow column), and with it no row is wider than the limit allows.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["AGUI_GIT_PERF_REPO"] != nil))
    func aLargeHistoryStaysConnectedAcrossPages() async throws {
        let git = Git(runner: SubprocessRunner())
        let info = try await git.inspect(URL(fileURLWithPath: ProcessInfo.processInfo.environment["AGUI_GIT_PERF_REPO"] ?? ""))
        let first = try await git.log(info)
        let second = try await git.log(info, skip: first.count)
        var unlimited = GraphLayout(maxLanes: .max)
        let rows = unlimited.add(first) + unlimited.add(second)
        Self.expectConnected(first + second, rows)

        let started = ContinuousClock.now
        let (limited, _) = await GraphLayout.add(first + second, to: GraphLayout())
        print("perf: laid out \(limited.count) rows in \(ContinuousClock.now - started); open lanes median \(rows.map(\.width).sorted()[rows.count / 2]), max \(rows.map(\.width).max() ?? 0)")
        #expect(limited.allSatisfy { $0.width <= GraphLayout.defaultMaxLanes + 1 })
    }
}
