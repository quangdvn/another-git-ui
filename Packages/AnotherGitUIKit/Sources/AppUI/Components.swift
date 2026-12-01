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

/// A status capsule: the color at low opacity behind colored text.
public struct Pill: View {
    private let title: String
    private let systemImage: String?
    private let color: Color

    public init(_ title: String, systemImage: String? = nil, color: Color) {
        self.title = title
        self.systemImage = systemImage
        self.color = color
    }

    public var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage).imageScale(.small)
            }
            Text(title)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.14), in: .capsule)
    }
}

/// A command the user should run in a terminal, in monospace with a copy button.
public struct CommandChip: View {
    private let command: String
    @State private var copied = false

    public init(_ command: String) {
        self.command = command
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
            .help("Copy command")
            .accessibilityLabel("Copy \(command)")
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
