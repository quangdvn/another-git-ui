import AppState
import SwiftUI

public enum WindowID {
    public static let main = "main"
}

/// The main window: a glass sidebar (system chrome) beside Claude-style content.
public struct RootView: View {
    private let setupStore: SetupCheckStore
    @State private var selection: SidebarItem? = .setup

    public init(setupStore: SetupCheckStore) {
        self.setupStore = setupStore
    }

    public var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Label("Setup", systemImage: "checklist")
                    .tag(SidebarItem.setup)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 280)
        } detail: {
            SetupCheckView(store: setupStore)
        }
        .tint(Theme.accentStrong)
        .frame(minWidth: 760, minHeight: 520)
    }
}

enum SidebarItem: Hashable {
    case setup
}
