import Foundation

/// Signals logins, logouts and account switches made in a terminal by watching gh's config directory.
/// gh replaces `hosts.yml` instead of editing it, so the directory itself changes.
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
            let descriptor = open(directory, O_EVTONLY)
            guard descriptor >= 0 else {
                continuation.finish()
                return
            }
            let queue = DispatchQueue(label: "io.github.quangdvn.AnotherGitUI.gh-config-watcher")
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor,
                eventMask: [.write, .rename, .delete, .link, .extend, .attrib],
                queue: queue
            )
            let pending = PendingWork()
            source.setEventHandler {
                pending.item?.cancel()
                let item = DispatchWorkItem { continuation.yield() }
                pending.item = item
                queue.asyncAfter(deadline: .now() + debounce, execute: item)
            }
            source.setCancelHandler { close(descriptor) }
            continuation.onTermination = { _ in source.cancel() }
            source.resume()
        }
    }
}

/// The debounce timer. Safe without a lock because only the watcher's serial queue touches it.
private final class PendingWork: @unchecked Sendable {
    var item: DispatchWorkItem?
}
