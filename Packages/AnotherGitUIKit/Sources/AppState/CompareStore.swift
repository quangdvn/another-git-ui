import Foundation
import GitEngine
import Observation

/// Two refs of a repository compared: the head's commits that the base lacks, the other way round, and the changes
/// since they forked.
@MainActor
@Observable
public final class CompareStore {
    public let repository: Repository
    public private(set) var refs: [Ref] = []
    public private(set) var base: Ref?
    public private(set) var head: Ref?
    public private(set) var comparison: Comparison?
    public private(set) var isComparing = false
    public private(set) var error: String?

    @ObservationIgnored private let git: Git

    public init(repository: Repository, git: Git) {
        self.repository = repository
        self.git = git
    }

    /// Loads the refs and compares the checked-out branch with the default branch (or the next most recent ref).
    public func load() async {
        do {
            refs = try await git.refs(in: repository)
            let current = refs.first(where: \.isHead) ?? refs.first
            var base = await git.defaultBranch(in: repository, among: refs)
            if base == nil || base == current {
                base = refs.first { $0 != current && $0.kind != .tag }
            }
            self.base = base
            head = current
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

    public func swap() async {
        (base, head) = (head, base)
        await compare()
    }

    private func compare() async {
        guard let base, let head else { return }
        isComparing = true
        defer { isComparing = false }
        let started = ContinuousClock.now
        do {
            let comparison = try await git.compare(base, head, in: repository)
            // A slower answer for refs chosen earlier must not replace the current one.
            guard base == self.base, head == self.head else { return }
            self.comparison = comparison
            error = nil
            log.notice("compare: ahead=\(comparison.ahead, privacy: .public) behind=\(comparison.behind, privacy: .public) files=\(comparison.files.count, privacy: .public) in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
        } catch {
            self.error = error.localizedDescription
        }
    }
}

extension RepositoryStore {
    public func compareStore() -> CompareStore {
        CompareStore(repository: info?.repository ?? repository, git: git)
    }
}
