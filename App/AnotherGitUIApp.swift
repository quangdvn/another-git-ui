import AppState
import AppUI
import GHAuth
import Shell
import SwiftUI

@main
struct AnotherGitUIApp: App {
    // Composition root: the only place real implementations are built.
    @State private var setupStore: SetupCheckStore = {
        let runner = SubprocessRunner()
        return SetupCheckStore(setupCheck: SetupCheck(locator: GhLocator(runner: runner), runner: runner))
    }()

    var body: some Scene {
        Window("Another Git UI", id: WindowID.main) {
            RootView(setupStore: setupStore)
        }
        .defaultSize(width: 980, height: 680)

        Settings {
            SettingsView()
        }

        MenuBarExtra("Another Git UI", systemImage: "arrow.triangle.pull") {
            MenuBarContent()
        }
    }
}
