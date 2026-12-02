import AppKit
import AppState
import QuartzCore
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

    /// Sets the app's appearance. Animated, every open window crossfades into it, over 0.3 s. A dissolve is what Apple
    /// suggests in place of motion, so it stays with Reduce Motion on. A switch that changes nothing does nothing, so
    /// a second caller can't replace the first one's fade with an empty one.
    @MainActor func apply(animated: Bool = false) {
        let app = NSApplication.shared
        guard app.appearance?.name != nsAppearance?.name else { return }
        let windows = animated ? app.windows.filter(\.isVisible) : []
        for window in windows {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.3
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            // Core Animation keeps a transition under `kCATransition`, so a newer fade replaces an older one.
            Self.transitionLayer(of: window)?.add(fade, forKey: kCATransition)
        }
        app.appearance = nsAppearance
        // Redraw now, in the transaction that carries the fades, so they end on the new look.
        for window in windows {
            window.contentView?.superview?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
    }

    /// The frame view's layer, which holds the title bar and toolbar as well as the content, else the content's.
    @MainActor static func transitionLayer(of window: NSWindow) -> CALayer? {
        window.contentView?.superview?.layer ?? window.contentView?.layer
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
        .onChange(of: appearance) { appearance.apply(animated: true) }
    }
}
