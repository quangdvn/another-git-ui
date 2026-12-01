import AppKit
import GHAuth
import SwiftUI

public enum SettingsKey {
    public static let ghPath = "ghPathOverride"
}

public struct SettingsView: View {
    @AppStorage(SettingsKey.ghPath) private var ghPathOverride = ""

    public init() {}

    public var body: some View {
        Form {
            Section {
                TextField("Path", text: $ghPathOverride, prompt: Text("Find automatically"))
                    .font(Theme.code)
                HStack {
                    Button("Choose…", action: choose)
                    Button("Find Automatically") { ghPathOverride = "" }
                        .disabled(ghPathOverride.isEmpty)
                }
            } header: {
                Text("GitHub CLI")
            } footer: {
                Text("Leave empty to find gh through your login shell, then in \(GhLocator.knownPaths.joined(separator: ", ")).")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/opt/homebrew/bin")
        panel.message = "Choose the gh executable"
        if panel.runModal() == .OK, let url = panel.url {
            ghPathOverride = url.path
        }
    }
}
