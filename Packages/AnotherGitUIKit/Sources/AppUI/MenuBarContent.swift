import AppKit
import SwiftUI

/// The menu-bar extra's menu. The review count and top PRs arrive in M1.
public struct MenuBarContent: View {
    @Environment(\.openWindow) private var openWindow

    public init() {}

    public var body: some View {
        Button("Open Another Git UI") {
            openWindow(id: WindowID.main)
            NSApp.activate()
        }
        SettingsLink {
            Text("Settings…")
        }
        Divider()
        Button("Quit Another Git UI") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
