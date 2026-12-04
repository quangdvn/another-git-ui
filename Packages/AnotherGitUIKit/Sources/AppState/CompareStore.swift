import Foundation
import GitEngine
import Observation
import Summaries

/// Two refs of a repository compared: the head's commits that the base lacks, the other way round, and the changes
/// since they forked.
@MainActor
@Observable
public final class CompareStore {
    public enum Tab: Hashable, Sendable {
        case ahead
        case behind
        case files
    }

    /// Why there's nothing to compare (BF-12).
    public enum Emptiness: Equatable, Sendable {
        case noCommits
        /// One branch and no other ref to compare it with.
        case onlyOneRef
    }

    public let repository: Repository
    public private(set) var refs: [Ref] = []
    public private(set) var base: Ref?
    public private(set) var head: Ref?
    /// Nil while a comparison is on its way: choosing another ref clears the one before (BF-12).
    public private(set) var comparison: Comparison?
    public private(set) var isComparing = false
    public private(set) var error: String?
    public var tab: Tab = .ahead
    private var hasLoadedRefs = false
    /// Explains the head's changes against the base, as a branch's (M8).
    @ObservationIgnored public private(set) lazy var explanation = SummaryStore(makeModel: makeTextModel) { [weak self] in
        guard let self else { throw CancellationError() }
        return try await self.changeToExplain()
    }

    @ObservationIgnored private let git: Git
    @ObservationIgnored private var comparing: Task<Void, Never>?
    @ObservationIgnored private let makeTextModel: @Sendable () throws -> any TextModel
    /// What to compare first, such as a branch chosen in the Branches tab and its base (M8); else HEAD's branch and the
    /// default branch.
    @ObservationIgnored private let preset: (base: Ref?, head: Ref?)

    public init(repository: Repository, git: Git, base: Ref? = nil, head: Ref? = nil,
                makeTextModel: @escaping @Sendable () throws -> any TextModel = { try FoundationTextModel() }) {
        self.repository = repository
        self.git = git
        preset = (base, head)
        self.makeTextModel = makeTextModel
    }

    /// Set once the refs are loaded, when there's no base or no head to compare.
    public var emptiness: Emptiness? {
        guard hasLoadedRefs, base == nil || head == nil else { return nil }
        return refs.isEmpty ? .noCommits : .onlyOneRef
    }

    /// Loads the refs and compares the checked-out branch with the default branch (or the next most recent ref).
    public func load() async {
        do {
            refs = try await git.refs(in: repository)
            let current = Self.ref(matching: preset.head, in: refs) ?? refs.first(where: \.isHead) ?? refs.first
            var base = await git.defaultBranch(in: repository, among: refs)
            if let chosen = Self.ref(matching: preset.base, in: refs) {
                base = chosen
            } else if base == nil || base == current {
                base = refs.first { $0 != current && $0.kind != .tag }
            }
            self.base = base
            head = current
            hasLoadedRefs = true
            await compare()
        } catch {
            self.error = error.localizedDescription
        }
    }

    public func choose(base: Ref? = nil, head: Ref? = nil) async {
        if let base {
            self.base = base
        }
        if let head {
            self.head = head
        }
        await compare()
    }

    /// The listed ref a preset names: refs read again come with the checked-out one marked.
    nonisolated static func ref(matching wanted: Ref?, in refs: [Ref]) -> Ref? {
        guard let wanted else { return nil }
        return refs.first { $0.kind == wanted.kind && $0.name == wanted.name }
    }

    public func swap() async {
        (base, head) = (head, base)
        await compare()
    }

    /// Stops the comparison on its way, git included.
    public func cancel() {
        comparing?.cancel()
    }

    /// After a comparison, a tab with nothing in it gives way to the first that has something: ahead, then behind, then
    /// files. Files still loading (nil) count as something.
    public nonisolated static func tab(after current: Tab, ahead: Int, behind: Int, files: Int?) -> Tab {
        func isEmpty(_ tab: Tab) -> Bool {
            switch tab {
            case .ahead: ahead == 0
            case .behind: behind == 0
            case .files: files == 0
            }
        }
        guard isEmpty(current) else { return current }
        return [Tab.ahead, .behind, .files].first { !isEmpty($0) } ?? current
    }

    /// One comparison at a time, in two stages: the counts and lists, then the files, which take much longer on a large
    /// range. A newer choice cancels the comparison before it, so its results can't land.
    private func compare() async {
        comparing?.cancel()
        comparison = nil
        error = nil
        explanation.reset()
        guard let base, let head else {
            isComparing = false
            return
        }
        isComparing = true
        let task = Task { await run(base, head) }
        comparing = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func run(_ base: Ref, _ head: Ref) async {
        let started = ContinuousClock.now
        func elapsed() -> Int { Int((ContinuousClock.now - started) / .milliseconds(1)) }
        do {
            let first = try await git.compare(base, head, in: repository)
            try Task.checkCancellation()
            comparison = first
            tab = Self.tab(after: tab, ahead: first.ahead, behind: first.behind, files: first.hasMergeBase ? nil : 0)
            log.notice("compare: ahead=\(first.ahead, privacy: .public) behind=\(first.behind, privacy: .public) in \(elapsed(), privacy: .public) ms")
            var files: [ChangedFile] = []
            var isPatchTooLarge = false
            if let mergeBase = first.mergeBase {
                (files, isPatchTooLarge) = try await git.changes(from: mergeBase, to: head, in: repository)
                try Task.checkCancellation()
            }
            comparison?.files = files
            comparison?.isPatchTooLarge = isPatchTooLarge
            tab = Self.tab(after: tab, ahead: first.ahead, behind: first.behind, files: files.count)
            log.notice("compare: files=\(files.count, privacy: .public) tooLarge=\(isPatchTooLarge, privacy: .public) in \(elapsed(), privacy: .public) ms")
        } catch {
            if !Task.isCancelled {
                self.error = error.localizedDescription
            }
        }
        if !Task.isCancelled {
            isComparing = false
        }
    }
}

extension RepositoryStore {
    /// A comparison of HEAD's branch with the default branch, or of `head` with `base` when given (M8).
    public func compareStore(base: Ref? = nil, head: Ref? = nil) -> CompareStore {
        CompareStore(repository: info?.repository ?? repository, git: git, base: base, head: head)
    }
}
