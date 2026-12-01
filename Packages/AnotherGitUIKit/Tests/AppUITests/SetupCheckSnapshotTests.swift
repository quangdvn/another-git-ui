import AppKit
import GHAuth
import SwiftUI
import Testing
@testable import AppUI

/// Renders the setup screen to PNGs in `$TMPDIR/AnotherGitUI-snapshots` for visual review.
@MainActor
@Suite struct SetupCheckSnapshotTests {
    enum Fixture: String, CaseIterable, Sendable {
        case mixed, ghMissing, noAccounts

        var report: SetupReport {
            let gh = GhLocation(path: "/opt/homebrew/bin/gh", source: .loginShell)
            switch self {
            case .mixed:
                return SetupReport(gh: gh, version: "2.106.0", accounts: [
                    GhAccount(
                        id: AccountID(host: "github.com", login: "octo-one"), isActive: true, status: .ok,
                        tokenSource: "keyring", scopes: ["repo", "read:org", "gist"], gitProtocol: "ssh"
                    ),
                    GhAccount(
                        id: AccountID(host: "github.com", login: "octo-two"), isActive: false,
                        status: .failed("HTTP 401: Bad credentials (https://api.github.com/)"),
                        tokenSource: "keyring", scopes: [], gitProtocol: "https"
                    ),
                    GhAccount(
                        id: AccountID(host: "ghe.example.com", login: "octo-ent"), isActive: true, status: .ok,
                        tokenSource: "keyring", scopes: ["repo"], gitProtocol: "https"
                    ),
                ])
            case .ghMissing:
                return SetupReport(problem: .ghNotFound)
            case .noAccounts:
                return SetupReport(gh: gh, version: "2.106.0")
            }
        }
    }

    @Test(arguments: Fixture.allCases)
    func rendersInLightAndDark(_ fixture: Fixture) throws {
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = SetupCheckContent(report: fixture.report, isChecking: false, recheck: {})
                .padding(40)
                .frame(width: 760)
                .background(Theme.canvas)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.write(view, appearance: appearance, name: "setup-\(fixture.rawValue)-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }
}

@MainActor
enum Snapshot {
    static let directory = FileManager.default.temporaryDirectory
        .appending(path: "AnotherGitUI-snapshots", directoryHint: .isDirectory)

    static func write(_ view: some View, appearance: NSAppearance.Name, name: String) throws -> URL {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        var image: CGImage?
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            image = renderer.cgImage
        }
        let png = try #require(image.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) })
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "\(name).png")
        try png.write(to: url)
        return url
    }
}
