import Foundation

/// Signals logins, logouts and account switches, made in a terminal or by the app.
/// gh 2.106 rewrites `hosts.yml` in place, which leaves its directory unchanged (BF-06). So the file is watched too,
/// and the directory for a `hosts.yml` that appears or is replaced.
public enum GhConfigWatcher {
    /// `$GH_CONFIG_DIR`, else `$XDG_CONFIG_HOME/gh`, else `~/.config/gh`.
    public static func directory(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: String = NSHomeDirectory()
    ) -> String {
        if let directory = environment["GH_CONFIG_DIR"], !directory.isEmpty {
            return directory
        }
        if let base = environment["XDG_CONFIG_HOME"], !base.isEmpty {
            return (base as NSString).appendingPathComponent("gh")
        }
        return (home as NSString).appendingPathComponent(".config/gh")
    }

    /// Yields once per burst of changes, `debounce` after the last one. Finishes at once if the directory is missing.
    public static func changes(in directory: String, debounce: DispatchTimeInterval = .milliseconds(300)) -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let watch = Watch(directory: directory, debounce: debounce) { continuation.yield() }
            guard watch.start() else {
                continuation.finish()
                return
            }
            continuation.onTermination = { _ in watch.stop() }
        }
    }
}

/// The directory's and `hosts.yml`'s sources and the debounce timer. Safe without a lock because only the watcher's
/// serial queue touches them.
private final class Watch: @unchecked Sendable {
    private let directory: String
    private let debounce: DispatchTimeInterval
    private let onChange: @Sendable () -> Void
    private let queue = DispatchQueue(label: "io.github.quangdvn.AnotherGitUI.gh-config-watcher")
    private var directorySource: (any DispatchSourceFileSystemObject)?
    private var hostsSource: (any DispatchSourceFileSystemObject)?
    private var hostsInode: ino_t?
    private var pending: DispatchWorkItem?

    init(directory: String, debounce: DispatchTimeInterval, onChange: @escaping @Sendable () -> Void) {
        self.directory = directory
        self.debounce = debounce
        self.onChange = onChange
    }

    func start() -> Bool {
        queue.sync {
            directorySource = source(directory) { [weak self] in
                self?.watchHosts()
                self?.changed()
            }
            watchHosts()
            return directorySource != nil
        }
    }

    func stop() {
        queue.async { [self] in
            directorySource?.cancel()
            hostsSource?.cancel()
            pending?.cancel()
        }
    }

    /// Follows `hosts.yml` when gh replaces, removes or creates it: another inode gets a new source.
    private func watchHosts() {
        let path = (directory as NSString).appendingPathComponent("hosts.yml")
        var info = stat()
        let inode = stat(path, &info) == 0 ? info.st_ino : nil
        guard inode != hostsInode else { return }
        hostsSource?.cancel()
        hostsSource = inode == nil ? nil : source(path) { [weak self] in
            self?.watchHosts()
            self?.changed()
        }
        hostsInode = hostsSource == nil ? nil : inode
    }

    private func changed() {
        pending?.cancel()
        let item = DispatchWorkItem { [onChange] in onChange() }
        pending = item
        queue.asyncAfter(deadline: .now() + debounce, execute: item)
    }

    private func source(_ path: String, handler: @escaping @Sendable () -> Void) -> (any DispatchSourceFileSystemObject)? {
        let descriptor = open(path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .rename, .delete, .link, .extend, .attrib],
            queue: queue
        )
        source.setEventHandler { handler() }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        return source
    }
}
