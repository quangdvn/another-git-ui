import AppKit
import SwiftUI
import Testing
@testable import AppUI

@MainActor
@Suite struct FocusSplitTests {
    /// A drag can't squeeze either side below its minimum (BF-05), nor the list past the screen's maximum.
    @Test func theDividerKeepsBothMinimums() {
        #expect(SplitWidths.listWidth(400, in: 1000) == 400)
        #expect(SplitWidths.listWidth(100, in: 1000) == SplitWidths.list)
        #expect(SplitWidths.listWidth(900, in: 1000) == 1000 - 1 - SplitWidths.detail)
        #expect(SplitWidths.listWidth(700, in: 1400, maximum: 560) == 560)
    }

    /// Each kind of screen opens with the panes it last showed, and the detail's buttons change and save only its own.
    @Test func eachKindOfScreenShowsAndSavesItsOwnPanes() throws {
        let suite = "io.github.quangdvn.AnotherGitUI.tests.FocusSplit"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(PaneFocus.list.rawValue, forKey: "paneFocus.inbox")

        let probe = PaneProbe()
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: VStack(spacing: 0) {
            FocusSplit(screen: "inbox", idealListWidth: 380) {
                ProbePane(name: "inbox list", probe: probe)
            } detail: {
                ProbePane(name: "inbox detail", probe: probe)
            }
            FocusSplit(screen: "repository", idealListWidth: 520) {
                ProbePane(name: "repository list", probe: probe)
            } detail: {
                ProbePane(name: "repository detail", probe: probe)
            }
        }
        .defaultAppStorage(defaults))
        window.orderFront(nil)
        Self.settle()
        #expect(probe.shown == ["inbox list", "repository list", "repository detail"])

        try #require(probe.controls["repository detail"]).set(.detail)
        Self.settle()
        #expect(probe.shown == ["inbox list", "repository detail"])
        #expect(defaults.string(forKey: "paneFocus.repository") == PaneFocus.detail.rawValue)
        #expect(defaults.string(forKey: "paneFocus.inbox") == PaneFocus.list.rawValue)

        try #require(probe.controls["repository detail"]).set(.both)
        Self.settle()
        #expect(probe.shown == ["inbox list", "repository list", "repository detail"])
    }

    /// Lets SwiftUI lay out, run the 0.2 s pane animation and report appearances.
    static func settle() {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.5))
    }
}

@MainActor
private final class PaneProbe {
    var shown: Set<String> = []
    var controls: [String: PaneControls] = [:]
}

private struct ProbePane: View {
    let name: String
    let probe: PaneProbe
    @Environment(\.paneControls) private var controls

    var body: some View {
        Color.clear
            .onAppear {
                probe.shown.insert(name)
                probe.controls[name] = controls
            }
            .onDisappear { probe.shown.remove(name) }
    }
}
