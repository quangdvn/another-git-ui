import AppKit
import AppState
import GHAuth
import SwiftUI

public struct SettingsView: View {
    private let model: AppModel
    private let hotKey: HotKeyController
    @AppStorage(SettingsKey.ghPath) private var ghPathOverride = ""
    @AppStorage(SettingsKey.notifyReviewRequests) private var notifyReviewRequests = false
    @AppStorage(SettingsKey.switchGhAccount) private var switchGhAccount = false
    @AppStorage(SettingsKey.appearance) private var appearance: Appearance = .system
    @State private var notificationsDenied = false

    public init(model: AppModel, hotKey: HotKeyController) {
        self.model = model
        self.hotKey = hotKey
    }

    public var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: $appearance) {
                    ForEach(Appearance.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Appearance")
            } footer: {
                Text("System follows the light or dark setting in macOS. The same switch is at the bottom of the sidebar.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            Section {
                LabeledContent("Show or hide Another Git UI") {
                    HotKeyRecorder(controller: hotKey)
                }
            } header: {
                Text("Keyboard")
            } footer: {
                Text(hotKey.registrationError ?? "Works from any app: it brings the window forward, or hides the app when it's in front.")
                    .font(.caption)
                    .foregroundStyle(hotKey.registrationError == nil ? Theme.textSecondary : Theme.warning)
            }
            Section {
                Toggle("Also switch gh's active account when I pick one here", isOn: $switchGhAccount)
            } header: {
                Text("Accounts")
            } footer: {
                Text("Off: the account you pick is shown here, and gh stays as it is. On: picking an account also runs gh auth switch, which changes the account gh uses in every terminal and agent.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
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
        .onChange(of: appearance) { appearance.apply(animated: true) }
        .background(ToolTipsWhenInactive())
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
