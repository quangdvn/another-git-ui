import Foundation
import GitHubAPI
import Observation

/// Says when a newer public release of the app exists (M6 step 8). It reads GitHub's latest release at most once a
/// day, without a token, and never downloads or installs anything.
@MainActor
@Observable
public final class UpdateCheck {
    public static let interval: TimeInterval = 24 * 60 * 60

    struct Saved: Codable, Equatable {
        var checkedAt: Date
        var etag: String?
        var latest: LatestRelease?
    }

    public let currentVersion: String
    /// The newest release on GitHub, as last read.
    public private(set) var latest: LatestRelease?
    public private(set) var checkedAt: Date?
    public var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: SettingsKey.checkForUpdates) }
    }

    /// The newest release, when checking is on and it's newer than this app.
    public var newer: LatestRelease? {
        guard isEnabled, let latest, Self.isNewer(latest.version, than: currentVersion) else { return nil }
        return latest
    }

    @ObservationIgnored private let feed: ReleaseFeed
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var etag: String?

    public init(currentVersion: String, feed: ReleaseFeed, defaults: UserDefaults, now: @escaping @Sendable () -> Date = { Date() }) {
        self.currentVersion = currentVersion
        self.feed = feed
        self.defaults = defaults
        self.now = now
        isEnabled = defaults.object(forKey: SettingsKey.checkForUpdates) as? Bool ?? true
        if let data = defaults.data(forKey: SettingsKey.updateCheck), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            latest = saved.latest
            checkedAt = saved.checkedAt
            etag = saved.etag
        }
    }

    /// Reads the latest release when checking is on and a day has passed since the last check. A failed read is
    /// tried again on the next call.
    public func checkIfDue() async {
        guard isEnabled else { return }
        if let checkedAt, now().timeIntervalSince(checkedAt) < Self.interval {
            return
        }
        do {
            switch try await feed.latest(etag: etag) {
            case .release(let release, let etag):
                latest = release
                self.etag = etag
            case .notModified:
                break
            case .none:
                latest = nil
                etag = nil
            }
            checkedAt = now()
            save()
            if let newer {
                log.notice("updates: \(newer.version, privacy: .public) is available (running \(self.currentVersion, privacy: .public))")
            } else {
                log.notice("updates: up to date (latest \(self.latest?.version ?? "none", privacy: .public), running \(self.currentVersion, privacy: .public))")
            }
        } catch {
            log.error("updates: check failed: \(String(describing: error), privacy: .private)")
        }
    }

    /// For the app's lifetime: check now if due, then look again every hour (a check runs only once a day).
    public func follow(sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) async {
        while !Task.isCancelled {
            await checkIfDue()
            do { try await sleep(.seconds(60 * 60)) } catch { return }
        }
    }

    /// Dotted numbers compared in order: 0.10.0 is newer than 0.9.0, and 0.3 equals 0.3.0. A suffix such as
    /// `-rc.1` is ignored; GitHub's latest release is never a prerelease.
    static func isNewer(_ version: String, than current: String) -> Bool {
        let new = numbers(version)
        let old = numbers(current)
        for index in 0..<max(new.count, old.count) {
            let lhs = index < new.count ? new[index] : 0
            let rhs = index < old.count ? old[index] : 0
            if lhs != rhs {
                return lhs > rhs
            }
        }
        return false
    }

    private static func numbers(_ version: String) -> [Int] {
        let core = version.split(separator: "-", maxSplits: 1).first ?? ""
        return core.split(separator: ".").map { Int($0) ?? 0 }
    }

    private func save() {
        guard let checkedAt else { return }
        let saved = Saved(checkedAt: checkedAt, etag: etag, latest: latest)
        defaults.set(try? JSONEncoder().encode(saved), forKey: SettingsKey.updateCheck)
    }
}
