import SwiftUI

/// The first-launch walkthrough (CR-11): a few short pages on the app's main ideas, in the CR-01 style. It opens once
/// per version after Setup passes, and again from App ▸ Show Walkthrough… or Help.
struct WalkthroughView: View {
    struct Page {
        let symbol: String
        let badge: String?
        let title: String
        let text: String
    }

    static let pages = [
        Page(symbol: "hand.wave", badge: nil, title: "Welcome to Another Git UI",
             text: "Your GitHub work and your local git history, side by side. It signs in with the gh accounts you already have, and tokens stay with gh and in memory."),
        Page(symbol: "person.2", badge: "terminal", title: "Your gh accounts",
             text: "Pick an account in the toolbar to see its work; gh's own active account changes only if you turn that on in Settings. Repositories are grouped by the account they belong to, and dragging one to another account changes it."),
        Page(symbol: "tray.full", badge: "bell.badge", title: "An inbox for pull requests",
             text: "Review requests, your pull requests, what's assigned to you and your mentions, refreshed in the background. New review requests can notify you."),
        Page(symbol: "text.bubble", badge: "checkmark.seal", title: "Review without the browser",
             text: "Read the overview, or let Explain sum it up on this Mac, then the changes in Files. Comment on lines, build up a pending review, follow the checks, and merge when it's ready."),
        Page(symbol: "point.3.connected.trianglepath.dotted", badge: "clock.arrow.circlepath", title: "Your local history",
             text: "Add a repository to see its commit graph, each commit's changes, a file's or a line's history, blame, and Compare between branches. Its header switches branches, and opens or starts their pull requests."),
        Page(symbol: "command", badge: "pin", title: "Getting around",
             text: "⌘K goes to any pull request, repository or command. Pin the repositories you use most, close a pane to give the other the whole width (⌥⌘1, ⌥⌘2), and set a global hotkey in Settings."),
    ]

    let onFinish: () -> Void
    @State var page = 0
    @FocusState private var isFocused: Bool

    private var isLast: Bool {
        page == Self.pages.count - 1
    }

    var body: some View {
        VStack(spacing: 0) {
            content(Self.pages[page])
                .id(page)
                .transition(.opacity)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            footer
        }
        .padding(28)
        .frame(width: 560, height: 440)
        .background(Theme.canvas)
        .animation(.easeInOut(duration: 0.2), value: page)
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onAppear { isFocused = true }
        .onKeyPress(.leftArrow) { move(-1) }
        .onKeyPress(.rightArrow) { move(1) }
        // Escape skips, on the last page too.
        .onExitCommand(perform: onFinish)
    }

    private func content(_ page: Page) -> some View {
        VStack(spacing: 18) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: page.symbol)
                    .font(.system(size: 46, weight: .regular))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 112, height: 112)
                    .background(Theme.sunken, in: .rect(cornerRadius: Theme.cardRadius + 8, style: .continuous))
                if let badge = page.badge {
                    Image(systemName: badge)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Theme.accentStrong)
                        .frame(width: 38, height: 38)
                        .background(Theme.surface, in: .circle)
                        .overlay(Circle().strokeBorder(Theme.border, lineWidth: 1))
                        .offset(x: 10, y: 10)
                }
            }
            .accessibilityHidden(true)
            Text(page.title)
                .font(Theme.display(28))
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(page.text)
                .font(.body)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: 440)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// The dots stay centred whatever the buttons' widths.
    private var footer: some View {
        ZStack {
            dots
            HStack(spacing: 8) {
                if !isLast {
                    Button("Skip", action: onFinish)
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                if page > 0 {
                    Button("Back") { _ = move(-1) }
                }
                Button(isLast ? "Get Started" : "Next") {
                    if isLast { onFinish() } else { _ = move(1) }
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accentStrong)
                .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
    }

    private var dots: some View {
        HStack(spacing: 8) {
            ForEach(Self.pages.indices, id: \.self) { index in
                Button { page = index } label: {
                    Circle()
                        .fill(index == page ? Theme.accentStrong : Theme.textTertiary.opacity(0.45))
                        .frame(width: 8, height: 8)
                }
                .buttonStyle(.plain)
                .help(Self.pages[index].title)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Page")
        .accessibilityValue("\(page + 1) of \(Self.pages.count)")
        .accessibilityAdjustableAction { direction in
            _ = move(direction == .increment ? 1 : -1)
        }
    }

    private func move(_ step: Int) -> KeyPress.Result {
        let target = page + step
        guard Self.pages.indices.contains(target) else { return .ignored }
        page = target
        return .handled
    }
}
