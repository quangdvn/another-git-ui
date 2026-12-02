import AppKit
import AppState
import GHAuth
import SwiftUI

/// Chooses which gh account the app shows, with the account's avatar and login in the toolbar (CR-04). gh's own
/// active account changes too only when Settings ▸ Accounts says so.
struct AccountPicker: View {
    let model: AppModel
    private let avatars = AvatarImages.shared

    var body: some View {
        if let selection = model.accounts.selection, !model.accounts.accounts.isEmpty {
            Menu {
                Picker("Account", selection: Binding(get: { model.accounts.selection }, set: { account in
                    if let account {
                        Task { await model.select(account) }
                    }
                })) {
                    ForEach(model.accounts.accounts) { account in
                        Label {
                            Text(Self.title(account))
                        } icon: {
                            Image(nsImage: avatars.image(for: model.accounts.avatars[account.id], size: 18) ?? Self.placeholder)
                        }
                        .tag(Optional(account.id))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: 6) {
                    if let image = avatars.image(for: model.accounts.avatars[selection], size: 20) {
                        Image(nsImage: image)
                    } else {
                        Monogram(text: selection.login, size: 20)
                    }
                    Text(selection.login)
                        .lineLimit(1)
                }
            }
            .help(Self.help(selection, isActive: model.accounts.accounts.first { $0.id == selection }?.isActive ?? false))
            .accessibilityLabel("Account \(selection.login) on \(selection.host)")
        }
    }

    static let placeholder = NSImage(systemSymbolName: "person.crop.circle", accessibilityDescription: nil) ?? NSImage()

    /// "octo", "octo · git.example.com", plus "· active in gh" for gh's active account.
    static func title(_ account: GhAccount) -> String {
        var title = account.id.login
        if account.id.host != "github.com" {
            title += " · \(account.id.host)"
        }
        if account.isActive {
            title += " · active in gh"
        }
        return title
    }

    static func help(_ account: AccountID, isActive: Bool) -> String {
        "Showing \(account.login) on \(account.host)" + (isActive ? " · gh's active account" : "")
    }
}

/// Avatars for menus and the toolbar, which can't show `AsyncImage`. Each URL loads once, without a token and
/// without a disk cache, and becomes a circle of the size asked for.
@MainActor
@Observable
final class AvatarImages {
    static let shared = AvatarImages()

    private var originals: [URL: NSImage] = [:]
    @ObservationIgnored private var circles: [String: NSImage] = [:]
    @ObservationIgnored private var loading: Set<URL> = []
    @ObservationIgnored private let session = URLSession(configuration: .ephemeral)

    func image(for url: URL?, size: CGFloat) -> NSImage? {
        guard let url else { return nil }
        guard let original = originals[url] else {
            load(url)
            return nil
        }
        let key = "\(url.absoluteString)@\(size)"
        if let circle = circles[key] {
            return circle
        }
        let circle = NSImage(size: NSSize(width: size, height: size), flipped: false) { bounds in
            NSBezierPath(ovalIn: bounds).addClip()
            original.draw(in: bounds)
            return true
        }
        circles[key] = circle
        return circle
    }

    private func load(_ url: URL) {
        guard !loading.contains(url) else { return }
        loading.insert(url)
        Task {
            if let (data, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200, let image = NSImage(data: data) {
                originals[url] = image
            }
        }
    }
}
