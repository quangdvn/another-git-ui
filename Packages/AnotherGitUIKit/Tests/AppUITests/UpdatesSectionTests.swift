import AppKit
import Foundation
import GitHubAPI
import SwiftUI
import Testing
@testable import AppState
@testable import AppUI

@MainActor
@Suite struct UpdatesSectionTests {
    func updates(_ name: String, latest: String?, running: String) throws -> UpdateCheck {
        let suite = "UpdatesSectionTests.\(name)"
        UserDefaults().removePersistentDomain(forName: suite)
        let defaults = try #require(UserDefaults(suiteName: suite))
        let release = latest.map { LatestRelease(version: $0, url: URL(string: "https://github.com/quangdvn/another-git-ui/releases/tag/v\($0)")!) }
        defaults.set(try JSONEncoder().encode(UpdateCheck.Saved(checkedAt: Date(), etag: nil, latest: release)), forKey: SettingsKey.updateCheck)
        let offline = FakeHTTPTransport { _ in throw URLError(.notConnectedToInternet) }
        return UpdateCheck(currentVersion: running, feed: ReleaseFeed(transport: offline, userAgent: "AnotherGitUI/\(running)"), defaults: defaults)
    }

    @Test func aNewerReleaseShowsInSettingsInLightAndDark() throws {
        let updates = try updates("newer", latest: "0.3.0", running: "0.2.0")
        #expect(updates.newer?.version == "0.3.0")
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = Form { UpdatesSection(updates: updates) }
                .formStyle(.grouped)
                .frame(width: 520)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.writeHosted(view, width: 520, appearance: appearance, name: "settings-updates-newer-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func theFooterSaysWhatTheCheckDoes() throws {
        let newest = try updates("newest", latest: "0.3.0", running: "0.3.0")
        #expect(UpdatesSection.footer(newest).hasPrefix("You have the newest release, 0.3.0."))
        newest.isEnabled = false
        #expect(UpdatesSection.footer(newest).hasPrefix("Off."))
    }
}
