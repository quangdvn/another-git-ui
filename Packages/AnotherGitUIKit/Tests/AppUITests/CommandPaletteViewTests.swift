import AppKit
import AppState
import GHAuth
import GitEngine
import GitHubAPI
import Shell
import Synchronization
import SwiftUI
import Testing
@testable import AppUI

@MainActor
@Suite struct CommandPaletteViewTests {
    static func items() -> [PaletteItem] {
        let pullRequests = [
            ("PR_1", "Review the commit graph layout", "quangdvn/another-git-ui", 15, InboxSection.reviewRequested),
            ("PR_2", "Fix reverse proxy headers", "octo-org/gateway", 482, .reviewRequested),
            ("PR_3", "Add a revision picker to blame", "octo-org/app", 97, .mentioned),
        ].map { id, title, repository, number, section in
            PaletteItem.pullRequest(PullRequestSummary(
                id: id, number: number, title: title, url: URL(string: "https://github.com/\(repository)/pull/\(number)")!, isDraft: false,
                updatedAt: .now, repository: repository, author: "octo", authorAvatarURL: nil, reviewDecision: nil, checkState: nil,
                additions: 1, deletions: 0, commentCount: 0
            ), in: section)
        }
        return pullRequests + [.repository(Repository(path: "/Users/octo/src/reverb"))]
            + PaletteCommand.all(accounts: [], selected: nil).map(PaletteItem.command)
    }

    /// One suite per test, emptied first, so test runs don't pile up files in ~/Library/Preferences.
    static func defaults(_ test: String) throws -> UserDefaults {
        let suite = "io.github.quangdvn.AnotherGitUI.tests.CommandPaletteView.\(test)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    static func store(recents: [String] = [], test: String) throws -> CommandPaletteStore {
        let defaults = try Self.defaults(test)
        defaults.set(recents, forKey: SettingsKey.paletteRecents)
        let store = CommandPaletteStore(defaults: defaults)
        store.open(items())
        return store
    }

    @Test(arguments: ["", "rev"])
    func rendersInLightAndDark(_ query: String) throws {
        let store = try Self.store(recents: ["repo:/Users/octo/src/reverb", "command:refresh"], test: "snapshot-\(query)")
        store.query = query
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = PaletteSnapshot(store: store)
                .padding(40)
                .background(Theme.canvas)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.write(view, appearance: appearance, name: "palette-\(query.isEmpty ? "recent" : query)-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    /// Real key events through a window, as the app gets them: typing filters, ↓ moves, Return chooses, Esc closes.
    @Test func keysTypedInTheSearchFieldDriveThePalette() throws {
        let store = try Self.store(test: "keys")
        var chosen: [PaletteItem] = []
        var dismissals = 0
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 700, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: CommandPaletteView(store: store, onChoose: { chosen.append($0) }) { dismissals += 1 })
        window.makeKeyAndOrderFront(nil)
        Self.settle()
        let editor = try #require(window.firstResponder as? NSTextView, "the search field has focus when the palette opens")
        #expect(editor.isFieldEditor)

        for character in "rev" {
            Self.press(String(character), keyCode: 0, in: window)
        }
        #expect(store.query == "rev")
        let ranked = store.results.map(\.id)
        #expect(ranked.count > 2)
        #expect(store.selection == ranked[0])

        Self.press(String(UnicodeScalar(NSDownArrowFunctionKey)!), keyCode: 125, function: true, in: window)
        #expect(store.selection == ranked[1])
        Self.press(String(UnicodeScalar(NSUpArrowFunctionKey)!), keyCode: 126, function: true, in: window)
        Self.press(String(UnicodeScalar(NSDownArrowFunctionKey)!), keyCode: 125, function: true, in: window)
        Self.press("\r", keyCode: 36, in: window)
        #expect(chosen.map(\.id) == [ranked[1]])
        #expect(store.recents.first == ranked[1])

        Self.press("\u{1B}", keyCode: 53, in: window)
        #expect(dismissals == 1)
    }

    /// The whole window, opened the way the Go to… menu command opens it: the search field takes focus from the
    /// sidebar, and choosing a pull request selects it in its inbox section.
    @Test func choosingAPullRequestInTheWindowShowsItInItsSection() async throws {
        let defaults = try Self.defaults("window")
        defaults.set("github.com/octo-one", forKey: SettingsKey.selectedAccount)
        let files = MemoryFiles()
        let tidy = PullRequestSummary(
            id: "PR_tidy", number: 12, title: "Tidy the release notes", url: URL(string: "https://github.com/octo-org/app/pull/12")!, isDraft: false,
            updatedAt: Date(timeIntervalSince1970: 1_000), repository: "octo-org/app", author: "octo", authorAvatarURL: nil, reviewDecision: nil,
            checkState: nil, additions: 3, deletions: 1, commentCount: 0
        )
        let inbox = Inbox(sections: [.mentioned: .init(totalCount: 1, pullRequests: [tidy])], fetchedAt: Date(timeIntervalSince1970: 1_000))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try await files.write(encoder.encode(inbox), "inbox.json", for: AccountID(host: "github.com", login: "octo-one"))
        let runner = FakeCommandRunner { _ in .exited(1) }
        let model = AppModel(runner: runner, setupCheck: SetupCheck(locator: GhLocator(runner: runner), runner: runner), files: files,
                             notifier: SilentNotifier(), defaults: defaults) { FakeHTTPTransport { _ in throw URLError(.notConnectedToInternet) } }
        #expect(model.navigation.sidebar == .inbox(.reviewRequested))

        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 1040, height: 700), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = NSHostingController(rootView: RootView(model: model))
        window.makeKeyAndOrderFront(nil)
        Self.settle()
        model.togglePalette()
        Self.settle()
        let editor = try #require(window.firstResponder as? NSTextView)
        #expect(editor.isFieldEditor)

        for character in "tidy" {
            Self.press(String(character), keyCode: 0, in: window)
        }
        #expect(model.palette.selection == "pr:PR_tidy")
        Self.press("\r", keyCode: 36, in: window)

        #expect(!model.navigation.isPaletteShown)
        #expect(model.navigation.sidebar == .inbox(.mentioned))
        #expect(model.navigation.pullRequests[.mentioned] == "PR_tidy")
    }

    static func press(_ characters: String, keyCode: UInt16, function: Bool = false, in window: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: function ? [.function, .numericPad] : [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
            )
            window.sendEvent(event!)
        }
        settle()
    }

    /// Lets SwiftUI apply focus, bindings and layout.
    static func settle() {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
    }
}

private struct SilentNotifier: ReviewRequestNotifier {
    func requestPermission() async -> Bool { false }
    func post(_ threads: [NotificationThread]) async {}
}

private final class MemoryFiles: FileStore {
    private let files = Mutex<[String: Data]>([:])

    func read(_ name: String, for account: AccountID) -> Data? {
        files.withLock { $0["\(account.host)/\(account.login)/\(name)"] }
    }

    func write(_ data: Data, _ name: String, for account: AccountID) async throws {
        files.withLock { $0["\(account.host)/\(account.login)/\(name)"] = data }
    }
}

/// The palette's parts without the text field, scroll view and glass, which ImageRenderer can't draw.
private struct PaletteSnapshot: View {
    let store: CommandPaletteStore

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                Text(store.query.isEmpty ? "Search pull requests, repositories and commands" : store.query)
                    .font(.system(size: 17))
                    .foregroundStyle(store.query.isEmpty ? Theme.textTertiary : Theme.text)
                Spacer()
            }
            .padding(.horizontal, 18)
            .frame(height: 54)
            Rectangle().fill(Theme.border).frame(height: 1)
            PaletteResults(results: Array(store.results.prefix(7)), selection: store.selection) { _ in }
            PaletteFooter()
        }
        .frame(width: CommandPaletteView.width)
        .background(Theme.surface, in: .rect(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Theme.border, lineWidth: 1)
        }
    }
}
