import AppState
import GHAuth
import SwiftUI

/// First-run check: is gh installed, which version, and which accounts can be used.
public struct SetupCheckView: View {
    private let store: SetupCheckStore
    @AppStorage(SettingsKey.ghPath) private var ghPathOverride = ""

    public init(store: SetupCheckStore) {
        self.store = store
    }

    public var body: some View {
        ScrollView {
            SetupCheckContent(
                report: store.report,
                isChecking: store.isChecking,
                ghPathOverride: ghPathOverride.isEmpty ? nil : ghPathOverride
            ) {
                Task { await refresh() }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.vertical, 36)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.canvas)
        .navigationTitle("Setup")
        .task(id: ghPathOverride) {
            if store.report != nil {
                // Debounce typing in Settings; the first check runs immediately.
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
            }
            await refresh()
        }
    }

    private func refresh() async {
        await store.refresh(ghPathOverride: ghPathOverride.isEmpty ? nil : ghPathOverride)
    }
}

/// The page content, without the scroll view, so snapshots can render it.
struct SetupCheckContent: View {
    let report: SetupReport?
    let isChecking: Bool
    var ghPathOverride: String?
    let recheck: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Connect your GitHub CLI")
                    .font(Theme.display())
                    .foregroundStyle(Theme.text)
                Text("Another Git UI signs in with the accounts you already use in gh. Tokens stay with gh and in memory; nothing is written to disk.")
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ghCard
            accountsCard
            HStack(spacing: 12) {
                Button(action: recheck) {
                    Label("Check Again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.accentStrong)
                .keyboardShortcut("r", modifiers: .command)
                .disabled(isChecking)
                if isChecking {
                    ProgressView().controlSize(.small)
                    Text("Checking…").foregroundStyle(Theme.textSecondary)
                } else if report?.isReady == true {
                    Pill("Ready", systemImage: "checkmark.circle.fill", color: Theme.success)
                }
            }
        }
    }

    private var ghCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    IconTile(systemImage: "terminal")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("GitHub CLI")
                            .font(.headline)
                            .foregroundStyle(Theme.text)
                        if let gh = report?.gh {
                            Text(gh.path)
                                .font(Theme.code)
                                .foregroundStyle(Theme.textSecondary)
                                .textSelection(.enabled)
                            Text(Self.label(for: gh.source))
                                .font(.caption)
                                .foregroundStyle(Theme.textTertiary)
                            if let ghPathOverride, gh.source != .settings {
                                Text("The path in Settings (\(ghPathOverride)) isn't an executable file, so this one is used.")
                                    .font(.caption)
                                    .foregroundStyle(Theme.warning)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } else {
                            Text(report == nil ? "Looking for gh…" : "Not found")
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    Spacer()
                    if let version = report?.version {
                        Pill("v\(version)", color: Theme.info)
                    }
                }
                if let problem = report?.problem {
                    ProblemNote(
                        message: [problem.errorDescription, problem.recoverySuggestion].compactMap(\.self).joined(separator: " "),
                        command: problem.fixCommand
                    )
                }
            }
        }
    }

    private var accountsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Accounts")
                        .font(Theme.heading())
                        .foregroundStyle(Theme.text)
                    Spacer()
                    if let count = report?.accounts.count, count > 0 {
                        Text(count == 1 ? "1 account" : "\(count) accounts")
                            .font(.caption)
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
                .padding(.bottom, 14)

                if let report, !report.accounts.isEmpty {
                    ForEach(Array(report.accounts.enumerated()), id: \.element.id) { index, account in
                        if index > 0 {
                            Rectangle().fill(Theme.border).frame(height: 1).padding(.vertical, 12)
                        }
                        AccountRow(account: account)
                    }
                } else if let report, report.problem == nil {
                    ProblemNote(message: "No accounts yet. Sign in with gh, then check again.", command: "gh auth login")
                } else {
                    Text(report == nil ? "Checking…" : "Accounts appear here once gh works.")
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }

    private static func label(for source: GhLocation.Source) -> String {
        switch source {
        case .settings: "Set in Settings"
        case .loginShell: "Found through your login shell"
        case .knownPath: "Found in a standard install location"
        }
    }
}

struct AccountRow: View {
    let account: GhAccount

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Monogram(text: account.login)
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.login)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.text)
                    Text(details)
                        .font(.caption)
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                }
                Spacer()
                if account.isActive {
                    Pill("Active in gh", color: Theme.accent)
                }
                statusPill
            }
            if let note {
                ProblemNote(message: note, command: account.fixCommand)
                    .padding(.leading, 44)
            }
        }
    }

    private var details: String {
        let source = account.tokenSource.hasPrefix("/")
            ? URL(fileURLWithPath: account.tokenSource).lastPathComponent
            : account.tokenSource
        let parts: [String?] = [
            account.host,
            source.isEmpty ? nil : "token in \(source)",
            account.gitProtocol.isEmpty ? nil : "git over \(account.gitProtocol)",
        ]
        return parts.compactMap(\.self).joined(separator: " · ")
    }

    @ViewBuilder private var statusPill: some View {
        switch account.status {
        case .ok where !account.missingScopes.isEmpty:
            Pill("Missing scopes", systemImage: "exclamationmark.circle", color: Theme.warning)
        case .ok:
            Pill("Signed in", systemImage: "checkmark", color: Theme.success)
        case .timedOut:
            Pill("Unreachable", systemImage: "wifi.exclamationmark", color: Theme.warning)
        case .failed:
            Pill("Sign-in needed", systemImage: "exclamationmark.triangle", color: Theme.danger)
        }
    }

    private var note: String? {
        switch account.status {
        case .ok where !account.missingScopes.isEmpty:
            "Needs the \(account.missingScopes.joined(separator: " and ")) \(account.missingScopes.count == 1 ? "scope" : "scopes") to show private repos and organization work."
        case .ok:
            nil
        case .timedOut:
            "Couldn't reach \(account.host). Check your connection, then check again."
        case .failed(let message):
            "gh reports: \(message)"
        }
    }
}

struct ProblemNote: View {
    let message: String
    let command: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message)
                .font(.callout)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let command {
                CommandChip(command)
            }
        }
    }
}
