import Foundation
import GitHubAPI
import Synchronization
import Testing
@testable import AppState

@MainActor
@Suite struct UpdateCheckTests {
    nonisolated static let url = URL(string: "https://github.com/quangdvn/another-git-ui/releases/tag/v0.3.0")!

    /// A suite named after the test, emptied first (skill `xcode-build-test`).
    func defaults(_ name: String) -> UserDefaults {
        let suite = "UpdateCheckTests.\(name)"
        UserDefaults().removePersistentDomain(forName: suite)
        return UserDefaults(suiteName: suite)!
    }

    final class Clock: Sendable {
        private let date = Mutex(Date(timeIntervalSince1970: 1_800_000_000))
        var now: Date { date.withLock { $0 } }
        func advance(by seconds: TimeInterval) { date.withLock { $0 += seconds } }
    }

    func check(_ defaults: UserDefaults, version: String = "0.2.0", clock: Clock = Clock(), reply: @escaping @Sendable (URLRequest) -> (Int, String)) -> (UpdateCheck, FakeHTTPTransport) {
        let transport = FakeHTTPTransport { request in
            let (status, body) = reply(request)
            return HTTPURLResponse.reply(status, body, headers: status == 200 ? ["ETag": #"W/"r1""#] : [:], to: request)
        }
        let check = UpdateCheck(currentVersion: version, feed: ReleaseFeed(transport: transport, userAgent: "AnotherGitUI/\(version)"), defaults: defaults) { clock.now }
        return (check, transport)
    }

    nonisolated static let release = #"{"tag_name":"v0.3.0","html_url":"https://github.com/quangdvn/another-git-ui/releases/tag/v0.3.0"}"#

    @Test(arguments: [("0.3.0", "0.2.0", true), ("0.10.0", "0.9.0", true), ("0.3.0", "0.3.0", false), ("0.2.0", "0.3.0", false), ("0.3", "0.3.0", false), ("1.0.0", "0.99.9", true)])
    func comparesVersionsByNumber(_ version: String, _ current: String, _ newer: Bool) {
        #expect(UpdateCheck.isNewer(version, than: current) == newer)
    }

    @Test func aNewerReleaseIsNoticedOnceADay() async {
        let clock = Clock()
        let (check, transport) = check(defaults("daily"), clock: clock) { request in
            request.value(forHTTPHeaderField: "If-None-Match") == nil ? (200, Self.release) : (304, "")
        }
        await check.checkIfDue()
        #expect(check.newer == LatestRelease(version: "0.3.0", url: Self.url))
        clock.advance(by: 60 * 60)
        await check.checkIfDue()
        #expect(transport.requests.count == 1)
        clock.advance(by: UpdateCheck.interval)
        await check.checkIfDue()
        #expect(transport.requests.count == 2)
        #expect(transport.requests[1].value(forHTTPHeaderField: "If-None-Match") == #"W/"r1""#)
        #expect(check.newer?.version == "0.3.0")
    }

    @Test func theNewestReleaseIsNoNotice() async {
        let (check, _) = check(defaults("newest"), version: "0.3.0") { _ in (200, Self.release) }
        await check.checkIfDue()
        #expect(check.latest?.version == "0.3.0")
        #expect(check.newer == nil)
    }

    @Test func turnedOffItNeitherAsksNorTells() async {
        let defaults = defaults("off")
        defaults.set(false, forKey: SettingsKey.checkForUpdates)
        let (check, transport) = check(defaults) { _ in (200, Self.release) }
        await check.checkIfDue()
        #expect(transport.requests.isEmpty)
        #expect(check.newer == nil)
    }

    @Test func theLastCheckOutlivesARelaunch() async {
        let defaults = defaults("relaunch")
        let clock = Clock()
        let (first, _) = check(defaults, clock: clock) { _ in (200, Self.release) }
        await first.checkIfDue()
        let (second, transport) = check(defaults, clock: clock) { _ in (500, "") }
        await second.checkIfDue()
        #expect(transport.requests.isEmpty)
        #expect(second.newer?.version == "0.3.0")
    }

    @Test func aFailedCheckIsTriedAgain() async {
        let calls = Mutex(0)
        let (check, transport) = check(defaults("retry")) { _ in
            calls.withLock { $0 += 1; return $0 } == 1 ? (502, #"{"message":"Server Error"}"#) : (200, Self.release)
        }
        await check.checkIfDue()
        #expect(check.checkedAt == nil && check.newer == nil)
        await check.checkIfDue()
        #expect(transport.requests.count == 2)
        #expect(check.newer?.version == "0.3.0")
    }
}
