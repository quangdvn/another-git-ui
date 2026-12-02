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
            let watch = EventStream(roots: roots, debounce: debounce) { continuation.yield() }
            guard !roots.isEmpty, watch.start() else {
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

/// The FSEvents stream and the debounce timer. Safe without a lock because only the watcher's serial queue touches them:
/// FSEvents calls back on it, and `start` and `stop` run on it.
private final class EventStream: @unchecked Sendable {
    let roots: [String]
    private let debounce: DispatchTimeInterval
    private let onChange: @Sendable () -> Void
    private let queue = DispatchQueue(label: "io.github.quangdvn.AnotherGitUI.repository-watcher")
    private var stream: FSEventStreamRef?
    private var pending: DispatchWorkItem?

    init(roots: [String], debounce: DispatchTimeInterval, onChange: @escaping @Sendable () -> Void) {
        self.roots = roots
        self.debounce = debounce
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
        let matters = flags.contains { $0 & rescan != 0 } || paths.contains { path in
            roots.contains { root in path.hasPrefix(root + "/") && RepositoryWatcher.matters(String(path.dropFirst(root.count + 1))) }
        }
        guard matters else { return }
        pending?.cancel()
        let item = DispatchWorkItem { [onChange] in onChange() }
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
