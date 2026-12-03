import AppKit
import SwiftUI

/// A content card: `surface` fill, hairline `border`, continuous corners.
public struct Card<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        content
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: .rect(cornerRadius: Theme.cardRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .strokeBorder(Theme.border, lineWidth: 1)
            }
    }
}

/// A status capsule: the color at low opacity behind colored text. The title says what it means, so the icon is
/// decoration and VoiceOver skips it (a checkmark would read "Selected").
public struct Pill: View {
    private let title: String
    private let systemImage: String?
    private let color: Color
    /// After the title, never truncated: a long title gives way first, as for a branch's "↑2 ↓1" (M7).
    private let detail: String?
    private let detailSystemImage: String?

    public init(_ title: String, systemImage: String? = nil, color: Color, detail: String? = nil, detailSystemImage: String? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.color = color
        self.detail = detail
        self.detailSystemImage = detailSystemImage
    }

    public var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
            Text(title)
                .lineLimit(1)
                .truncationMode(.middle)
            if let detail {
                Text(detail)
                    .monospacedDigit()
                    .fixedSize()
            }
            if let detailSystemImage {
                Image(systemName: detailSystemImage)
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.14), in: .capsule)
    }
}

/// A command the user should run in a terminal, in monospace with a copy button. A path uses it too, with its own
/// copy label (BF-13).
public struct CommandChip: View {
    private let command: String
    private let copyLabel: String
    @State private var copied = false

    public init(_ command: String, copyLabel: String = "Copy command") {
        self.command = command
        self.copyLabel = copyLabel
    }

    public var body: some View {
        HStack(spacing: 10) {
            Text(command)
                .font(Theme.code)
                .foregroundStyle(Theme.text)
                .textSelection(.enabled)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                copied = true
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .foregroundStyle(copied ? Theme.success : Theme.textSecondary)
            }
            .buttonStyle(.plain)
            .help(copyLabel)
            .accessibilityLabel("\(copyLabel): \(command)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Theme.sunken, in: .rect(cornerRadius: Theme.controlRadius, style: .continuous))
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}

/// Lays its subviews out in rows and moves whole items to the next row, so identifiers never break mid-word.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(for: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(for: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for item in row.items {
                subviews[item.index].place(at: CGPoint(x: x, y: y + (row.height - item.size.height) / 2), proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var items: [(index: Int, size: CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(for maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            // An item wider than a whole row gets the row's width, so it truncates instead of overflowing.
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            if !row.items.isEmpty, row.width + spacing + size.width > maxWidth {
                rows.append(row)
                row = Row()
            }
            row.width += (row.items.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.items.append((index, size))
        }
        if !row.items.isEmpty {
            rows.append(row)
        }
        return rows
    }
}

/// Caps a view's width without stretching it, as `frame(maxWidth:)` would.
struct CappedWidth: Layout {
    var maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: min(proposal.width ?? .infinity, maxWidth), height: proposal.height)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Buttons with their titles when they fit, else with only their icons. Each button's title stays its help tag and
/// accessibility label.
struct AdaptiveButtons<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { content() }
                .labelStyle(.titleAndIcon)
            HStack(spacing: 8) { content() }
                .labelStyle(.iconOnly)
        }
    }
}

/// An SF Symbol on a small sunken tile, used to lead a card.
struct IconTile: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(Theme.accent)
            .frame(width: 36, height: 36)
            .background(Theme.sunken, in: .rect(cornerRadius: Theme.controlRadius, style: .continuous))
    }
}

/// The first letter of a login in a tinted circle; also the avatar placeholder.
struct Monogram: View {
    let text: String
    var size: CGFloat = 32

    var body: some View {
        Text(text.prefix(1).uppercased())
            .font(.system(size: size * 0.44, weight: .semibold, design: .serif))
            .foregroundStyle(Theme.accentStrong)
            .frame(width: size, height: size)
            .background(Theme.accent.opacity(0.16), in: .circle)
            .accessibilityHidden(true)
    }
}

/// Lets its window show tooltips while another app is in front (BF-08). People often read this window with their
/// editor active, and AppKit otherwise shows tooltips only in the active app.
struct ToolTipsWhenInactive: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        Hook()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Hook: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.allowsToolTipsWhenApplicationIsInactive = true
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }
    }
}
