import CoreServices
import Foundation

/// Signals changes to what a repository's view shows, made in a terminal, an editor or by the app (BF-11): HEAD, the
/// refs, `packed-refs` and the worktrees. Staging, object writes, logs and a fetch with nothing new change none of them.
public enum RepositoryWatcher {
    /// Yields once per burst of changes in these git directories, `debounce` after the last one. Finishes at once if
    /// they can't be watched.
    public static func changes(in gitDirectories: [String], debounce: DispatchTimeInterval = .milliseconds(300)) -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let roots = gitDirectories.compactMap(canonical)
            let watch = EventStream(roots: roots, debounce: debounce, matters: { path in
                roots.contains { root in path.hasPrefix(root + "/") && matters(String(path.dropFirst(root.count + 1))) }
            }) { _, _ in continuation.yield() }
            guard !roots.isEmpty, watch.start() else {
                continuation.finish()
                return
            }
            continuation.onTermination = { _ in watch.stop() }
        }
    }

    /// Yields the edits to a worktree's files and to its staging area (M7), once per burst, `debounce` after the last
    /// one: what `git status` and `git diff` read. The rest of the git directory, a linked worktree's `.git` file and
    /// paths outside the worktree don't count. Finishes at once if they can't be watched.
    public static func workingTreeEdits(in worktree: String, gitDirectory: String, debounce: DispatchTimeInterval = .milliseconds(300)) -> AsyncStream<WorkingTreeEdits> {
        // At most one burst waits: one that comes while another waits joins it, so a slow reader gets no backlog and no
        // edit is lost.
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            guard let root = canonical(worktree), let gitDirectory = canonical(gitDirectory) else {
                continuation.finish()
                return
            }
            let index = gitDirectory + "/index"
            let watch = EventStream(roots: [root, gitDirectory], debounce: debounce, matters: { path in
                path == index || (path.hasPrefix(root + "/") && !path.hasPrefix(gitDirectory + "/") && path != root + "/.git")
            }) { paths, isRescan in
                var edits = WorkingTreeEdits(isRescan: isRescan || paths.count > WorkingTreeEdits.maxPaths)
                if !edits.isRescan {
                    for path in paths {
                        if path == index {
                            edits.touchesIndex = true
                        } else {
                            edits.paths.insert(String(path.dropFirst(root.count + 1)))
                        }
                    }
                }
                if case .dropped(let waiting) = continuation.yield(edits) {
                    // `edits` took the place of the burst that was waiting: both go back as one.
                    continuation.yield(waiting.merged(with: edits))
                }
            }
            guard watch.start() else {
                continuation.finish()
                return
            }
            continuation.onTermination = { _ in watch.stop() }
        }
    }

    /// Whether a change at `path`, relative to a git directory, changes what the view shows.
    static func matters(_ path: String) -> Bool {
        guard !path.hasSuffix(".lock") else { return false }
        if path == "HEAD" || path == "packed-refs" || path.hasPrefix("refs/") {
            return true
        }
        // A worktree added or removed, or another worktree's HEAD; not its index.
        let parts = path.split(separator: "/")
        return parts.first == "worktrees" && (parts.count == 2 || (parts.count == 3 && parts[2] == "HEAD"))
    }

    /// FSEvents reports real paths: `/private/var/…` for a folder under `/var`.
    private static func canonical(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}

/// What changed in a worktree during one burst of edits (M7).
public struct WorkingTreeEdits: Sendable, Equatable {
    /// Past this many paths a burst, such as a checkout or an install into an ignored folder, counts as a rescan.
    static let maxPaths = 1_000

    /// The edited files and folders, relative to the worktree's top level.
    public var paths: Set<String>
    /// The staging area changed: `git add`, a commit, a checkout, a reset or a stash.
    public var touchesIndex: Bool
    /// FSEvents dropped or merged events, or there were too many to list, so anything may have changed.
    public var isRescan: Bool

    public init(paths: Set<String> = [], touchesIndex: Bool = false, isRescan: Bool = false) {
        self.paths = paths
        self.touchesIndex = touchesIndex
        self.isRescan = isRescan
    }

    /// These edits and `other`, as one burst.
    public func merged(with other: WorkingTreeEdits) -> WorkingTreeEdits {
        let paths = paths.union(other.paths)
        let isRescan = isRescan || other.isRescan || paths.count > Self.maxPaths
        return WorkingTreeEdits(paths: isRescan ? [] : paths, touchesIndex: touchesIndex || other.touchesIndex, isRescan: isRescan)
    }

    /// Whether the edits may change the diffs of the changes `status` lists: a path it names, a file inside a folder
    /// it lists as untracked, or the staging area.
    public func touch(_ status: WorkingStatus) -> Bool {
        touchesIndex || isRescan || paths.contains { path in
            status.paths.contains(path) || status.untrackedPaths.contains { $0.hasSuffix("/") && path.hasPrefix($0) }
        }
    }
}

/// The FSEvents stream and the debounce timer. Safe without a lock because only the watcher's serial queue touches them:
/// FSEvents calls back on it, and `start` and `stop` run on it.
private final class EventStream: @unchecked Sendable {
    let roots: [String]
    private let debounce: DispatchTimeInterval
    /// Whether a changed path, as FSEvents reports it, counts.
    private let matters: @Sendable (String) -> Bool
    /// The paths that counted since the last call, and whether FSEvents asked for a rescan.
    private let onChange: @Sendable (Set<String>, Bool) -> Void
    private let queue = DispatchQueue(label: "io.github.quangdvn.AnotherGitUI.repository-watcher")
    private var stream: FSEventStreamRef?
    private var pending: DispatchWorkItem?
    private var collected: Set<String> = []
    private var isRescan = false

    init(roots: [String], debounce: DispatchTimeInterval, matters: @escaping @Sendable (String) -> Bool, onChange: @escaping @Sendable (Set<String>, Bool) -> Void) {
        self.roots = roots
        self.debounce = debounce
        self.matters = matters
        self.onChange = onChange
    }

    func start() -> Bool {
        queue.sync {
            // A linked worktree's git directory lies inside the common one, which is watched anyway.
            let watched = roots.filter { root in !roots.contains { root != $0 && root.hasPrefix($0 + "/") } }
            // The stream keeps this object unretained; `stop` invalidates it before letting go of `self`.
            var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
            let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
            guard let stream = FSEventStreamCreate(nil, repositoryEvents, &context, watched as CFArray,
                                                   FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.1, flags) else { return false }
            FSEventStreamSetDispatchQueue(stream, queue)
            guard FSEventStreamStart(stream) else {
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
                return false
            }
            self.stream = stream
            return true
        }
    }

    func stop() {
        queue.async { [self] in
            pending?.cancel()
            pending = nil
            if let stream {
                FSEventStreamStop(stream)
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
            }
            stream = nil
        }
    }

    /// On the queue. A dropped or coalesced history (`MustScanSubDirs`) counts as a change.
    func received(_ paths: [String], flags: [FSEventStreamEventFlags]) {
        let rescan = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged)
        let needsRescan = flags.contains { $0 & rescan != 0 }
        let counted = paths.filter(matters)
        guard needsRescan || !counted.isEmpty else { return }
        isRescan = isRescan || needsRescan
        // Past the limit only the count matters, so the set stops growing there.
        if collected.count <= WorkingTreeEdits.maxPaths {
            collected.formUnion(counted)
        }
        pending?.cancel()
        // It holds `self` until it runs or the next one replaces it; `pending` lets go of it as it runs.
        let item = DispatchWorkItem { [self] in
            pending = nil
            let (paths, rescan) = (collected, isRescan)
            collected = []
            isRescan = false
            onChange(paths, rescan)
        }
        pending = item
        queue.asyncAfter(deadline: .now() + debounce, execute: item)
    }
}

/// FSEvents' C callback: a file-scope function, so it captures nothing.
private func repositoryEvents(
    _ stream: ConstFSEventStreamRef, _ info: UnsafeMutableRawPointer?, _ count: Int, _ paths: UnsafeMutableRawPointer,
    _ flags: UnsafePointer<FSEventStreamEventFlags>, _ ids: UnsafePointer<FSEventStreamEventId>
) {
    guard let info else { return }
    let watch = Unmanaged<EventStream>.fromOpaque(info).takeUnretainedValue()
    let list = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
    watch.received(list, flags: Array(UnsafeBufferPointer(start: flags, count: count)))
}

extension Git {
    /// The git directory and, for a linked worktree, the common directory its refs live in (BF-11).
    public func gitDirectories(of repository: Repository) async throws -> [String] {
        let lines = try await run(["rev-parse", "--absolute-git-dir", "--path-format=absolute", "--git-common-dir"], in: repository).stdoutText
            .split(separator: "\n").map(String.init)
        return lines.reduce(into: []) { unique, line in
            if !unique.contains(line) {
                unique.append(line)
            }
        }
    }
}
