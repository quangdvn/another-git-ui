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
            UpdatesSection(updates: model.updates)
            AutolinksSection(autolinks: model.customAutolinks, save: model.setCustomAutolinks)
            EditorsSection(installed: Editor.installed)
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

/// The daily check for a newer public release (M6 step 8).
struct UpdatesSection: View {
    @Bindable var updates: UpdateCheck
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            Toggle("Check for new releases once a day", isOn: $updates.isEnabled)
            if updates.isEnabled, let newer = updates.newer {
                LabeledContent("Another Git UI \(newer.version) is available.") {
                    Button("Open the Release Page") { openURL(newer.url) }
                }
            }
        } header: {
            Text("Updates")
        } footer: {
            Text(Self.footer(updates))
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        }
        .onChange(of: updates.isEnabled) {
            guard updates.isEnabled else { return }
            Task { await updates.checkIfDue() }
        }
    }

    static func footer(_ updates: UpdateCheck) -> String {
        let status = if !updates.isEnabled {
            "Off."
        } else if updates.newer == nil, updates.checkedAt != nil {
            "You have the newest release, \(updates.currentVersion)."
        } else {
            "You have \(updates.currentVersion)."
        }
        return "\(status) The check reads this app's latest release on GitHub, without your token. Nothing is downloaded or installed."
    }
}

/// The editor that opens folders and files, and what an editor runs to open the app at its line (M8).
struct EditorsSection: View {
    let installed: [Editor]
    @AppStorage(SettingsKey.editor) private var editorID = ""

    var body: some View {
        Section {
            if installed.isEmpty {
                LabeledContent("Open files in", value: "Finder: no editor found")
            } else {
                Picker("Open files in", selection: Binding(get: { Editor.chosen(editorID, among: installed)?.id ?? "" }, set: { editorID = $0 })) {
                    ForEach(installed) { Text($0.name).tag($0.id) }
                }
            }
            SnippetBox(title: "VS Code tasks", caption: "Paste into Tasks: Open User Tasks, then run one with Tasks: Run Task.", text: Self.vsCodeTasks)
            SnippetBox(title: "JetBrains External Tools",
                       caption: "Settings ▸ Tools ▸ External Tools ▸ +, once for each: Program open, and these Arguments.", text: Self.jetBrainsArguments)
        } header: {
            Text("Editors")
        } footer: {
            Text("Open in the editor, from a blame, a history or a diff, opens the file at that line. The tasks and tools open the app at the line you're on in your editor. Blame and history count lines as of the last commit, so lines added or removed above it and not committed shift it. Xcode can't pass the file and line.")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    static let vsCodeTasks = """
        {
          "version": "2.0.0",
          "tasks": [
            {
              "label": "Blame in Another Git UI",
              "type": "process",
              "command": "open",
              "args": ["another-git-ui://blame?line=${lineNumber}&path=${file}"],
              "presentation": { "reveal": "never" },
              "problemMatcher": []
            },
            {
              "label": "Line History in Another Git UI",
              "type": "process",
              "command": "open",
              "args": ["another-git-ui://history?line=${lineNumber}&path=${file}"],
              "presentation": { "reveal": "never" },
              "problemMatcher": []
            }
          ]
        }
        """

    static let jetBrainsArguments = """
        "another-git-ui://blame?line=$LineNumber$&path=$FilePath$"
        "another-git-ui://history?line=$LineNumber$&path=$FilePath$"
        """
}

/// Text to paste somewhere else, shown as it is, and a button that copies it.
struct SnippetBox: View {
    let title: String
    let caption: String
    let text: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(copied ? "Copied" : "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copied = true
                }
                .accessibilityLabel("Copy the \(title)")
            }
            ScrollView([.horizontal, .vertical]) {
                Text(text)
                    .font(.caption.monospaced())
                    .foregroundStyle(Theme.text)
                    .textSelection(.enabled)
                    .fixedSize()
                    .padding(8)
            }
            .defaultScrollAnchor(.topLeading)
            .frame(height: min(CGFloat(text.split(separator: "\n").count) * 14 + 18, 160))
            .background(Theme.sunken, in: .rect(cornerRadius: Theme.controlRadius, style: .continuous))
        }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}

/// The user's own autolink patterns (M7): a prefix, such as `ABC-`, and the page its keys go to.
struct AutolinksSection: View {
    let autolinks: [CustomAutolink]
    let save: ([CustomAutolink]) -> Void
    @State private var prefix = ""
    @State private var template = ""
    @State private var isAlphanumeric = false

    var body: some View {
        Section {
            ForEach(autolinks, id: \.self) { autolink in
                LabeledContent {
                    Button("Remove \(autolink.prefix)", systemImage: "minus.circle") {
                        save(autolinks.filter { $0 != autolink })
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Remove \(autolink.prefix)")
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(autolink.prefix + (autolink.isAlphanumeric ? "<key>" : "<num>"))
                            .font(Theme.code)
                        Text(autolink.urlTemplate)
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
            TextField("Prefix", text: $prefix, prompt: Text("ABC-"))
                .font(Theme.code)
            TextField("Link", text: $template, prompt: Text("https://tracker.example.com/browse/ABC-<num>"))
                .font(Theme.code)
            Toggle("Keys can have letters, not only digits", isOn: $isAlphanumeric)
            Button("Add Autolink", action: add)
                .disabled(Self.autolink(prefix: prefix, template: template, isAlphanumeric: isAlphanumeric) == nil)
        } header: {
            Text("Autolinks")
        } footer: {
            Text("Commit messages link #123, GH-123, owner/name#123, commit IDs and URLs by themselves. Add a tracker's keys here, such as ABC-123: <num> in the link takes what follows the prefix. A repository's own autolinks on GitHub are added where its account can read them.")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    /// A prefix without spaces, and an http or https link with `<num>` in it; nil otherwise.
    static func autolink(prefix: String, template: String, isAlphanumeric: Bool) -> CustomAutolink? {
        let prefix = prefix.trimmingCharacters(in: .whitespaces)
        let template = template.trimmingCharacters(in: .whitespaces)
        guard !prefix.isEmpty, !prefix.contains(where: \.isWhitespace), template.contains("<num>"),
              let url = URL(string: template.replacingOccurrences(of: "<num>", with: "1")), ["http", "https"].contains(url.scheme?.lowercased()), url.host() != nil
        else { return nil }
        return CustomAutolink(prefix: prefix, urlTemplate: template, isAlphanumeric: isAlphanumeric)
    }

    /// A pattern with the same prefix is replaced.
    private func add() {
        guard let autolink = Self.autolink(prefix: prefix, template: template, isAlphanumeric: isAlphanumeric) else { return }
        save(autolinks.filter { $0.prefix != autolink.prefix } + [autolink])
        prefix = ""
        template = ""
        isAlphanumeric = false
    }
}

