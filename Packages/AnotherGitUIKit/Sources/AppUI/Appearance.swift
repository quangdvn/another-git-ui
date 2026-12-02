import AppKit
import AppState
import SwiftUI

/// Light, dark, or whatever macOS uses (CR-12). It's set on the whole app, so sheets, Settings, the menu-bar extra and
/// AppKit and web views follow; `Theme`'s colours are dynamic.
public enum Appearance: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark

    public var id: Self { self }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var systemImage: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }

    /// Nil follows macOS.
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    /// The saved choice; System when there's none.
    static func saved(in defaults: UserDefaults) -> Appearance {
        defaults.string(forKey: SettingsKey.appearance).flatMap(Appearance.init(rawValue:)) ?? .system
    }

    /// At launch, before the window draws, so it doesn't flash in the other appearance.
    @MainActor public static func applySaved(_ defaults: UserDefaults = .standard) {
        saved(in: defaults).apply()
    }

    @MainActor func apply() {
        NSApplication.shared.appearance = nsAppearance
    }
}

/// The sidebar's bottom bar (CR-12): Settings, and the appearance one click away.
struct SidebarFooter: View {
    @AppStorage(SettingsKey.appearance) private var appearance: Appearance = .system
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        HStack(spacing: 10) {
            Button {
                openSettings()
            } label: {
                Label("Settings", systemImage: "gearshape")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 14))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Theme.textSecondary)
            .help("Settings (⌘,)")
            Picker("Appearance", selection: $appearance) {
                ForEach(Appearance.allCases) { option in
                    Label(option.title, systemImage: option.systemImage)
                        .labelStyle(.iconOnly)
                        .tag(option)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Appearance: \(appearance.title)")
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .onChange(of: appearance) { appearance.apply() }
    }
}
