import AppKit
import AppState
import GHAuth
import SwiftUI

public struct SettingsView: View {
    private let model: AppModel
    @AppStorage(SettingsKey.ghPath) private var ghPathOverride = ""
    @AppStorage(SettingsKey.notifyReviewRequests) private var notifyReviewRequests = false
    @State private var notificationsDenied = false

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Section {
                Toggle("Notify me about new review requests", isOn: $notifyReviewRequests)
            } header: {
                Text("Notifications")
            } footer: {
                Text(notificationsDenied
                     ? "Notifications are turned off for Another Git UI. Allow them in System Settings › Notifications."
                     : "Checked about once a minute with GitHub's notifications API. Unchanged results cost no rate limit.")
                    .font(.caption)
                    .foregroundStyle(notificationsDenied ? Theme.warning : Theme.textSecondary)
            }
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
        .onChange(of: ghPathOverride) {
            model.scheduleCheck()
        }
        .onChange(of: notifyReviewRequests) {
            guard notifyReviewRequests else { return }
            Task {
                let granted = await model.requestNotificationPermission()
                notificationsDenied = !granted
                if !granted {
                    notifyReviewRequests = false
                }
            }
        }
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
