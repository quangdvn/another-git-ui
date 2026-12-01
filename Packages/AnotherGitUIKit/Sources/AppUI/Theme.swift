import AppKit
import SwiftUI

/// CR-01 tokens for the content layer (Claude-style). Navigation chrome stays system Liquid Glass.
public enum Theme {
    public static let canvas = Color(light: 0xFAF9F5, dark: 0x262624)
    public static let surface = Color(light: 0xFFFFFF, dark: 0x30302E)
    public static let sunken = Color(light: 0xF0EEE6, dark: 0x1F1E1D)
    public static let border = Color(light: 0xE8E6DC, dark: 0x3E3E3A)

    public static let text = Color(light: 0x141413, dark: 0xFAF9F5)
    public static let textSecondary = Color(light: 0x5E5D59, dark: 0xC2C0B6)
    public static let textTertiary = Color(light: 0x73726C, dark: 0x9C9A92)

    public static let accent = Color(light: 0xD97757, dark: 0xD97757)
    /// For filled controls with white labels; also the App target's `AccentColor`.
    public static let accentStrong = Color(light: 0xC6613F, dark: 0xC6613F)

    public static let success = Color(light: 0x788C5D, dark: 0x8FA570)
    public static let info = Color(light: 0x6A9BCC, dark: 0x7FA9D6)
    public static let warning = Color(light: 0xC99A2E, dark: 0xD9B055)
    public static let danger = Color(light: 0xBF4D43, dark: 0xD9695F)

    /// Syntax colors: the palette's accents, darkened in light mode so code keeps a 4.5:1 contrast on the canvas.
    public static let syntaxKeyword = Color(light: 0xB4532F, dark: 0xE39274)
    public static let syntaxString = Color(light: 0x56722F, dark: 0xA9BF86)
    public static let syntaxNumber = Color(light: 0xA8433A, dark: 0xE38A80)
    public static let syntaxType = Color(light: 0x8A6414, dark: 0xDDB65C)
    public static let syntaxFunction = Color(light: 0x3A6A9B, dark: 0x8DB5DE)

    public static let cardRadius: CGFloat = 14
    public static let controlRadius: CGFloat = 8

    /// Large serif page title (New York).
    public static func display(_ size: CGFloat = 30) -> Font {
        .system(size: size, weight: .regular, design: .serif)
    }

    /// Serif section heading (New York).
    public static func heading(_ size: CGFloat = 19) -> Font {
        .system(size: size, weight: .medium, design: .serif)
    }

    public static let code = Font.system(.callout, design: .monospaced)
}

extension Color {
    /// Follows the effective appearance, including the high-contrast variants.
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            NSColor(rgb: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        })
    }
}

private extension NSColor {
    convenience init(rgb: UInt32) {
        self.init(
            srgbRed: CGFloat(rgb >> 16 & 0xFF) / 255,
            green: CGFloat(rgb >> 8 & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1
        )
    }
}
