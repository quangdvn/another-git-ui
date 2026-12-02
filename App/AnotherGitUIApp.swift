import AppIntents
import AppKit
import AppState
import AppUI
import GHAuth
import GitHubAPI
import Shell
import SwiftUI

@main
struct AnotherGitUIApp: App {
    @State private var model: AppModel
    @State private var hotKey = HotKeyController()

    init() {
        Appearance.applySaved()
        // Composition root: the only place real implementations are built.
        let runner = SubprocessRunner()
        let model = AppModel(
            runner: runner,
            setupCheck: SetupCheck(locator: GhLocator(runner: runner), runner: runner),
            files: DiskFileStore(),
            notifier: UserNotificationNotifier(),
            isAppActive: { NSApplication.shared.isActive },
            makeTransport: { URLSessionTransport() }
        )
        _model = State(initialValue: model)
        // App Intents (Shortcuts, Spotlight, Siri) reach the same model through `@Dependency`.
        AppDependencyManager.shared.add(dependency: model)
        // Runs for the app's lifetime, so the menu bar stays current while the window is closed.
        Task { await model.run() }
    }

    var body: some Scene {
        Window("Another Git UI", id: WindowID.main) {
            RootView(model: model)
        }
        .defaultSize(width: 1040, height: 700)
        .commands {
            AppCommands(model: model)
        }

        Settings {
            SettingsView(model: model, hotKey: hotKey)
        }

        MenuBarExtra {
            MenuBarContent(model: model)
        } label: {
            MenuBarLabel(model: model, hotKey: hotKey)
        }
    }
}
