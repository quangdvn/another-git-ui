import AppKit
import SwiftUI

/// CR-01 tokens for the content layer (Claude-style). Navigation chrome stays system Liquid Glass.
public enum Theme {
    public static let canvas = Color(nsColor: Palette.canvas)
    public static let surface = Color(nsColor: Palette.surface)
    public static let sunken = Color(nsColor: Palette.sunken)
    public static let border = Color(nsColor: Palette.border)

    public static let text = Color(nsColor: Palette.text)
    public static let textSecondary = Color(nsColor: Palette.textSecondary)
    public static let textTertiary = Color(nsColor: Palette.textTertiary)

    public static let accent = Color(nsColor: Palette.accent)
    /// For filled controls with white labels; also the App target's `AccentColor`.
    public static let accentStrong = Color(nsColor: Palette.accentStrong)

    public static let success = Color(nsColor: Palette.success)
    public static let info = Color(nsColor: Palette.info)
    public static let warning = Color(nsColor: Palette.warning)
    public static let danger = Color(nsColor: Palette.danger)

    /// Syntax colors: the palette's accents, darkened in light mode so code keeps a 4.5:1 contrast on the canvas.
    public static let syntaxKeyword = Color(nsColor: Palette.syntaxKeyword)
    public static let syntaxString = Color(nsColor: Palette.syntaxString)
    public static let syntaxNumber = Color(nsColor: Palette.syntaxNumber)
    public static let syntaxType = Color(nsColor: Palette.syntaxType)
    public static let syntaxFunction = Color(nsColor: Palette.syntaxFunction)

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

/// The tokens as AppKit colors, for views AppKit draws (the diff's text). Each follows the effective appearance,
/// including the high-contrast variants.
enum Palette {
    static let canvas = NSColor(light: 0xFAF9F5, dark: 0x262624)
    static let surface = NSColor(light: 0xFFFFFF, dark: 0x30302E)
    static let sunken = NSColor(light: 0xF0EEE6, dark: 0x1F1E1D)
    static let border = NSColor(light: 0xE8E6DC, dark: 0x3E3E3A)

    static let text = NSColor(light: 0x141413, dark: 0xFAF9F5)
    static let textSecondary = NSColor(light: 0x5E5D59, dark: 0xC2C0B6)
    static let textTertiary = NSColor(light: 0x73726C, dark: 0x9C9A92)

    static let accent = NSColor(light: 0xD97757, dark: 0xD97757)
    static let accentStrong = NSColor(light: 0xC6613F, dark: 0xC6613F)

    static let success = NSColor(light: 0x788C5D, dark: 0x8FA570)
    static let info = NSColor(light: 0x6A9BCC, dark: 0x7FA9D6)
    static let warning = NSColor(light: 0xC99A2E, dark: 0xD9B055)
    static let danger = NSColor(light: 0xBF4D43, dark: 0xD9695F)

    static let syntaxKeyword = NSColor(light: 0xB4532F, dark: 0xE39274)
    static let syntaxString = NSColor(light: 0x56722F, dark: 0xA9BF86)
    static let syntaxNumber = NSColor(light: 0xA8433A, dark: 0xE38A80)
    static let syntaxType = NSColor(light: 0x8A6414, dark: 0xDDB65C)
    static let syntaxFunction = NSColor(light: 0x3A6A9B, dark: 0x8DB5DE)

    /// CR-02: three strengths of one hue per change, as GitHub draws diffs: a quiet row, a stronger gutter, and the
    /// strongest mark on changed words. Text keeps at least 8:1, line numbers 4.5:1 and syntax colors 3:1 on them.
    static let diffAddedLine = NSColor(light: 0x788C5D, dark: 0x8FA570, lightAlpha: 0.16, darkAlpha: 0.14)
    static let diffRemovedLine = NSColor(light: 0xBF4D43, dark: 0xD9695F, lightAlpha: 0.12, darkAlpha: 0.14)
    static let diffAddedGutter = NSColor(light: 0x788C5D, dark: 0x8FA570, lightAlpha: 0.26, darkAlpha: 0.24)
    static let diffRemovedGutter = NSColor(light: 0xBF4D43, dark: 0xD9695F, lightAlpha: 0.20, darkAlpha: 0.22)
    static let diffAddedWord = NSColor(light: 0x788C5D, dark: 0x8FA570, lightAlpha: 0.34, darkAlpha: 0.30)
    static let diffRemovedWord = NSColor(light: 0xBF4D43, dark: 0xD9695F, lightAlpha: 0.26, darkAlpha: 0.30)
    /// A calm, translucent blue, so a selection reads as one on added, removed and unchanged rows alike.
    static let diffSelection = NSColor(light: 0x6A9BCC, dark: 0x7FA9D6, lightAlpha: 0.26, darkAlpha: 0.30)
    /// The empty side of a split row.
    static let diffFiller = NSColor(light: 0xF0EEE6, dark: 0x1F1E1D, lightAlpha: 0.5, darkAlpha: 0.5)
    static let diffContextGutter = NSColor(light: 0xF0EEE6, dark: 0x1F1E1D, lightAlpha: 0.6, darkAlpha: 0.6)
}

extension NSColor {
    convenience init(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) {
        self.init(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(rgb: isDark ? dark : light, alpha: isDark ? darkAlpha : lightAlpha)
        }
    }

    private convenience init(rgb: UInt32, alpha: CGFloat) {
        self.init(
            srgbRed: CGFloat(rgb >> 16 & 0xFF) / 255,
            green: CGFloat(rgb >> 8 & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: alpha
        )
    }
}
