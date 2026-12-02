import AppKit
import AppState
import GHAuth
import QuartzCore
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

    /// CR-11: every walkthrough page, light and dark.
    @Test func walkthroughPagesRenderInLightAndDark() throws {
        for page in WalkthroughView.pages.indices {
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let view = WalkthroughView(onFinish: {}, page: page)
                    .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
                let url = try Snapshot.write(view, appearance: appearance, name: "walkthrough-\(page + 1)-\(suffix)")
                #expect(FileManager.default.fileExists(atPath: url.path))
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

    /// CR-12: the saved appearance, and what each choice sets on the app (nil follows macOS).
    @Test func appearanceChoices() throws {
        let defaults = try Self.defaults("choices")
        #expect(Appearance.saved(in: defaults) == .system)
        defaults.set("dark", forKey: SettingsKey.appearance)
        #expect(Appearance.saved(in: defaults) == .dark)
        defaults.set("sepia", forKey: SettingsKey.appearance)
        #expect(Appearance.saved(in: defaults) == .system)
        #expect(Appearance.system.nsAppearance == nil)
        #expect(Appearance.light.nsAppearance?.name == .aqua)
        #expect(Appearance.dark.nsAppearance?.name == .darkAqua)
    }

    /// CR-12 and BF-08: the sidebar's appearance switch shows the choice, picks one, and gives each icon its tooltip.
    @Test func appearanceSwitchSegments() {
        var chosen = Appearance.dark
        let switcher = AppearanceSwitch(selection: Binding(get: { chosen }, set: { chosen = $0 }))
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 200, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: switcher)
        window.orderFront(nil)
        window.displayIfNeeded()
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        guard let control = all(window.contentView!).compactMap({ $0 as? NSSegmentedControl }).first else {
            Issue.record("no segmented control")
            return
        }
        #expect((0..<control.segmentCount).map { control.toolTip(forSegment: $0) } == Appearance.allCases.map(\.help))
        #expect(control.selectedSegment == 2)
        control.selectedSegment = 1
        _ = control.sendAction(control.action, to: control.target)
        #expect(chosen == .light)
    }

    /// CR-12: an animated switch crossfades each open window; a switch that changes nothing adds no fade.
    @Test func switchingCrossfadesOpenWindows() throws {
        let app = NSApplication.shared
        let before = app.appearance
        defer { app.appearance = before }
        app.appearance = NSAppearance(named: .aqua)
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: Text("Hello").padding())
        window.orderFront(nil)
        window.displayIfNeeded()
        let frame = try #require(Appearance.transitionLayer(of: window))

        Appearance.dark.apply(animated: true)
        #expect(app.appearance?.name == .darkAqua)
        #expect((frame.animation(forKey: kCATransition) as? CATransition)?.type == .fade)

        frame.removeAllAnimations()
        Appearance.dark.apply(animated: true)
        #expect(frame.animation(forKey: kCATransition) == nil)
    }

    /// CR-12: the sidebar's footer, with Dark chosen, in light and dark.
    @Test func sidebarFooterRendersInLightAndDark() throws {
        let defaults = try Self.defaults("footer")
        defaults.set(Appearance.dark.rawValue, forKey: SettingsKey.appearance)
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            // The footer has no background of its own: in the app it sits on the sidebar's glass.
            let view = SidebarFooter()
                .background(Theme.sunken)
                .defaultAppStorage(defaults)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.writeHosted(view, width: 240, appearance: appearance, name: "sidebar-footer-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    /// One suite per test, emptied first, so test runs don't pile up files in ~/Library/Preferences.
    static func defaults(_ test: String) throws -> UserDefaults {
        let suite = "io.github.quangdvn.AnotherGitUI.tests.Appearance.\(test)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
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

    /// Renders through a window, for views AppKit draws (ImageRenderer leaves an `NSViewRepresentable` blank).
    static func writeHosted(_ view: some View, width: CGFloat, appearance: NSAppearance.Name, name: String) throws -> URL {
        let host = NSHostingView(rootView: view.frame(width: width))
        host.appearance = NSAppearance(named: appearance)
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: width, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        host.frame.size = host.fittingSize
        window.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "\(name).png")
        try png.write(to: url)
        return url
    }
}
