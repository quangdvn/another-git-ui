import AppState
import GHAuth
import GitEngine
import SwiftUI

/// A sidebar section title: the account a group of repositories belongs to (CR-03).
struct RepositoryGroupHeader: View {
    let kind: RepositoryGroup.Kind
    let avatarURL: URL?
    /// The toolbar's account: its label is in the primary colour, the other groups' in the secondary one (CR-05).
    var isShown = false
    var count = 0
    private let avatars = AvatarImages.shared

    var body: some View {
        label
            .foregroundStyle(isShown ? Theme.text : Theme.textSecondary)
            .accessibilityValue((count == 1 ? "1 repository" : "\(count) repositories") + (isShown ? ", shown in the toolbar" : ""))
    }

    @ViewBuilder private var label: some View {
        switch kind {
        case .account(let account):
            HStack(spacing: 6) {
                if let image = avatars.image(for: avatarURL, size: 16) {
                    Image(nsImage: image)
                } else {
                    Monogram(text: account.login, size: 16)
                }
                Text(account.host == "github.com" ? account.login : "\(account.login) · \(account.host)")
            }
            .help("Repositories of \(account.login): their GitHub lookups use this account")
        case .other:
            Label("Other GitHub", systemImage: "questionmark.circle")
                .help("No signed-in account could be matched, so lookups use the account in the toolbar. Right-click a repository ▸ Account to choose one.")
        case .localOnly:
            Label("Local only", systemImage: "internaldrive")
                .help("Repositories without a GitHub remote")
        case .pending:
            Text("Repositories")
        }
    }
}

/// "Account ▸" in a repository's context menu: pin one of the accounts, or go back to detecting it.
struct RepositoryAccountMenu: View {
    let model: AppModel
    let repository: Repository

    var body: some View {
        let pinned = model.repositoryAccounts.pin(for: repository)
        Menu("Account") {
            ForEach(model.accounts.accounts) { account in
                Button {
                    Task { await model.pinAccount(account.id, for: repository) }
                } label: {
                    if pinned == account.id {
                        Label(account.id.description, systemImage: "checkmark")
                    } else {
                        Text(account.id.description)
                    }
                }
            }
            Divider()
            Button("Detect Automatically") {
                Task { await model.pinAccount(nil, for: repository) }
            }
            .disabled(pinned == nil)
        }
    }
}

/// The repository header's account chip: which account its GitHub lookups use, how that was found (help tag),
/// and a menu to choose another (CR-03).
struct RepositoryAccountChip: View {
    let state: RepositoryAccounts.State?
    let avatarURL: URL?
    let accounts: [AccountID]
    let pin: (AccountID?) -> Void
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
                Button(account.description) { pin(account) }
            }
            Divider()
            Button("Detect Automatically") { pin(nil) }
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
        case .pinned: "You chose \(account.login) for this repository"
        case .sshKey(let file): "Matched the SSH key \(file), which is on \(account.login)"
        case .httpsUser: "The remote's URL names \(account.login)"
        case .onlyAccess: "\(account.login) is the only signed-in account that can see this repository"
        case .onlyPush: "\(account.login) is the only signed-in account that can push here"
        case .owner: "The repository belongs to \(account.login)"
        }
    }
}
