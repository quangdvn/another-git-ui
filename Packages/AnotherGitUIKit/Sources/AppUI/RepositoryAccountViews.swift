import AppState
import GHAuth
import GitEngine
import SwiftUI

/// A sidebar group's label: the account a group of repositories belongs to (CR-03).
struct RepositoryGroupHeader: View {
    let kind: RepositoryGroup.Kind
    let avatarURL: URL?
    /// The toolbar's account: its label is in the primary colour, the other groups' in the secondary one (CR-05).
    var isShown = false
    var count = 0
    private let avatars = AvatarImages.shared

    var body: some View {
        label
            .foregroundStyle(color)
            // One element, so VoiceOver reads the help and the count once.
            .accessibilityElement(children: .combine)
            .help(help)
            .accessibilityValue((count == 1 ? "1 repository" : "\(count) repositories") + (isShown ? ", shown in the toolbar" : ""))
    }

    private var color: Color {
        isShown ? Theme.text : Theme.textSecondary
    }

    @ViewBuilder private var label: some View {
        switch kind {
        // A Label, like the other groups, so the sidebar puts every icon and title in the same columns (BF-09).
        case .account(let account):
            Label {
                Text(account.host == "github.com" ? account.login : "\(account.login) · \(account.host)")
            } icon: {
                if let image = avatars.image(for: avatarURL, size: 16) {
                    Image(nsImage: image)
                } else {
                    Monogram(text: account.login, size: 16)
                }
            }
        // The icons take the label's colour, not the sidebar's accent, so groups don't look like repositories.
        case .other:
            Label { Text("Other GitHub") } icon: { Image(systemName: "questionmark.circle").foregroundStyle(color) }
        case .localOnly:
            Label { Text("Local only") } icon: { Image(systemName: "internaldrive").foregroundStyle(color) }
        case .pending:
            Text("Repositories")
        }
    }

    private var help: String {
        switch kind {
        case .account(let account): "Repositories of \(account.login): their GitHub lookups use this account"
        case .other: "No signed-in account could be matched, so lookups use the account in the toolbar. Right-click a repository ▸ Account to choose one."
        case .localOnly: "Repositories without a GitHub remote"
        case .pending: ""
        }
    }
}

/// Stands in for the repositories at launch, until each one's account is worked out, so that they then appear at once,
/// each in its section (BF-18).
struct RepositoriesLoadingRow: View {
    var body: some View {
        Label {
            Text("Loading repositories…")
        } icon: {
            ProgressView().controlSize(.small)
        }
        .foregroundStyle(Theme.textSecondary)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Loading repositories")
    }
}

/// "Account ▸" in a repository's context menu: choose one of the accounts, or go back to detecting it.
struct RepositoryAccountMenu: View {
    let model: AppModel
    let repository: Repository

    var body: some View {
        let chosen = model.repositoryAccounts.choice(for: repository)
        Menu("Account") {
            ForEach(model.accounts.accounts) { account in
                Button {
                    Task { await model.chooseAccount(account.id, for: repository) }
                } label: {
                    if chosen == account.id {
                        Label(account.id.description, systemImage: "checkmark")
                    } else {
                        Text(account.id.description)
                    }
                }
            }
            Divider()
            Button("Detect Automatically") {
                Task { await model.chooseAccount(nil, for: repository) }
            }
            .disabled(chosen == nil)
        }
    }
}

/// The repository header's account chip: which account its GitHub lookups use, how that was found (help tag),
/// and a menu to choose another (CR-03).
struct RepositoryAccountChip: View {
    let state: RepositoryAccounts.State?
    let avatarURL: URL?
    let accounts: [AccountID]
    let choose: (AccountID?) -> Void
    private let avatars = AvatarImages.shared

    var body: some View {
        switch state {
        case .account(let account, let source):
            chip(account.login, color: Theme.info, avatar: avatars.image(for: avatarURL, size: 14))
                .help(Self.explanation(source, account: account))
                .accessibilityLabel("Account \(account.login). \(Self.explanation(source, account: account))")
        case .unknown:
            chip("Account unknown", color: Theme.warning, avatar: nil)
                .help("No signed-in account could be matched, so GitHub lookups use the account in the toolbar. Choose one here.")
        case .localOnly, nil:
            EmptyView()
        }
    }

    private func chip(_ title: String, color: Color, avatar: NSImage?) -> some View {
        Menu {
            ForEach(accounts, id: \.self) { account in
                Button(account.description) { choose(account) }
            }
            Divider()
            Button("Detect Automatically") { choose(nil) }
        } label: {
            HStack(spacing: 4) {
                if let avatar {
                    Image(nsImage: avatar)
                } else {
                    Image(systemName: "person.crop.circle").imageScale(.small)
                }
                Text(title).lineLimit(1)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: .capsule)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    static func explanation(_ source: RepositoryAccounts.Source, account: AccountID) -> String {
        switch source {
        case .chosen: "You chose \(account.login) for this repository"
        case .sshKey(let file): "Matched the SSH key \(file), which is on \(account.login)"
        case .httpsUser: "The remote's URL names \(account.login)"
        case .onlyAccess: "\(account.login) is the only signed-in account that can see this repository"
        case .onlyPush: "\(account.login) is the only signed-in account that can push here"
        case .owner: "The repository belongs to \(account.login)"
        }
    }
}
