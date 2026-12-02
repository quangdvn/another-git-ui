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

    /// The tooltip of its segment in the sidebar, which shows only an icon (BF-08).
    var help: String {
        switch self {
        case .system: "Match macOS, light or dark"
        case .light: "Always light"
        case .dark: "Always dark"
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
            AppearanceSwitch(selection: $appearance)
                .fixedSize()
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .onChange(of: appearance) { appearance.apply(animated: true) }
    }
}

/// System, Light and Dark as icons, each with its own tooltip and VoiceOver name. A SwiftUI segmented `Picker` gives its
/// segments no tooltips (BF-08), so this is AppKit's segmented control.
struct AppearanceSwitch: NSViewRepresentable {
    @Binding var selection: Appearance

    func makeNSView(context: Context) -> NSSegmentedControl {
        let images = Appearance.allCases.map { NSImage(systemSymbolName: $0.systemImage, accessibilityDescription: $0.title) ?? NSImage() }
        let control = NSSegmentedControl(images: images, trackingMode: .selectOne, target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        for (index, option) in Appearance.allCases.enumerated() {
            control.setToolTip(option.help, forSegment: index)
        }
        control.setAccessibilityLabel("Appearance")
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.selection = $selection
        control.selectedSegment = Appearance.allCases.firstIndex(of: selection) ?? 0
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: $selection)
    }

    @MainActor
    final class Coordinator: NSObject {
        var selection: Binding<Appearance>

        init(selection: Binding<Appearance>) {
            self.selection = selection
        }

        @objc func changed(_ control: NSSegmentedControl) {
            selection.wrappedValue = Appearance.allCases[control.selectedSegment]
        }
    }
}
