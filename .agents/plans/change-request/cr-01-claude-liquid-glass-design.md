# CR-01: Claude-style content on Apple Liquid Glass

Requested by the owner on 2026-12-01. Status: accepted; applies from M0 to every UI step in M0–M4.

"Dynamic Glass" in the request means Apple's **Liquid Glass**. No API by that name exists in the macOS 26 SDK; Apple describes Liquid Glass as "dynamic and expressive".

## Principle: two layers, each with one owner

- **Navigation layer = Liquid Glass.** The sidebar, toolbar, menu-bar panel, sheets and floating controls use system glass. Don't paint over it; tint it only for the single primary action.
- **Content layer = Claude.** The canvas, cards, lists, diffs and text use the warm Anthropic palette, serif headings and calm spacing. Don't put glass on content: Apple's guidelines reserve glass for controls that float above content.

## Tokens (`AppUI.Theme`; views never use raw hex or system grays)

| Token | Light | Dark | Use |
|---|---|---|---|
| `canvas` | `#FAF9F5` | `#262624` | window content background |
| `surface` | `#FFFFFF` | `#30302E` | cards, rows |
| `sunken` | `#F0EEE6` | `#1F1E1D` | code chips, wells |
| `border` | `#E8E6DC` | `#3E3E3A` | 1 px hairlines |
| `text` | `#141413` | `#FAF9F5` | primary text |
| `textSecondary` | `#5E5D59` | `#C2C0B6` | secondary text |
| `textTertiary` | `#73726C` | `#9C9A92` | captions, placeholders |
| `accent` | `#D97757` | `#D97757` | icons, pills, focus, progress |
| `accentStrong` | `#C6613F` | `#C6613F` | filled controls with white text (≈4:1), the `AccentColor` asset, prominent glass tint |
| `success` | `#788C5D` | `#8FA570` | CI passed, signed in |
| `info` | `#6A9BCC` | `#7FA9D6` | links, neutral states |
| `warning` | `#C99A2E` | `#D9B055` | pending, expiring |
| `danger` | `#BF4D43` | `#D9695F` | failed, sign-in needed |
| `diffAddedLine` / `diffRemovedLine` | `success` 16% / `danger` 12% | 14% / 14% | changed rows (CR-02) |
| `diffAddedGutter` / `diffRemovedGutter` | 26% / 20% | 24% / 22% | their line-number gutters |
| `diffAddedWord` / `diffRemovedWord` | 34% / 26% | 30% / 30% | changed words |
| `diffSelection` | `info` 26% | `info` 30% | selected diff text |

The base colors are Anthropic's published brand palette (Dark `#141413`, Light `#faf9f5`, Mid Gray `#b0aea5`, Light Gray `#e8e6dc`, Orange `#d97757`, Blue `#6a9bcc`, Green `#788c5d`), from the `brand-guidelines` skill in github.com/anthropics/skills. The dark-mode and state shades are our own, chosen from the same family.

## Type, shape, motion

- **Type:**
  - Headings and detail titles use New York (`design: .serif`) in regular or medium weight.
  - UI text uses SF Pro. Code, SHAs and paths use SF Mono.
  - Don't bundle Anthropic's licensed fonts or Poppins/Lora; the system fonts keep the app small.
- **Shape:**
  - Continuous corners: 14 pt for cards, 8 pt for controls; chips and pills are capsules. Keep corners concentric with the glass around them.
  - Use hairline borders instead of shadows; at most one soft shadow, for popovers.
- **Spacing:** a 4 pt grid. Cards have 16–20 pt padding, pages 32–40 pt, and prose (PR bodies) is capped at about 760 pt wide.
- **Motion:** 0.2–0.3 s ease-out. Morph glass with `GlassEffectContainer` and `glassEffectID`. Respect Reduce Motion, and Reduce Transparency (show solid `surface` fills instead of glass).

## SwiftUI APIs (checked in the macOS 26 SDK, all macOS 26.0+)

- `glassEffect(_:in:)` with `Glass.regular`, `.clear` and `.identity`, plus `.tint(_:)` and `.interactive()`
- `GlassEffectContainer`, `glassEffectID(_:in:)`, `glassEffectUnion(id:namespace:)`, `glassEffectTransition(_:)`
- `.buttonStyle(.glass)` and `.buttonStyle(.glassProminent)`
- `backgroundExtensionEffect()` and `scrollEdgeEffectStyle(_:for:)`
- `NavigationSplitView` sidebars, toolbars, `MenuBarExtra` and sheets get glass automatically with the macOS 26 SDK; don't override their backgrounds.

## Rules

- **Buttons:** the one primary action per view uses `.buttonStyle(.glassProminent)` with `.tint(Theme.accentStrong)`; secondary actions use `.glass`.
- **Selection and focus** follow the app accent: the App target's `AccentColor` asset is `accentStrong`.
- **Status** is shown as a tinted capsule (the color at about 14 % opacity, with colored text), never a saturated fill.
- **Empty and error states:** a serif headline, one sentence, and the exact command (a copyable code chip) or button that fixes it.
- **Branding:** no Anthropic logos, wordmarks, Claude spark or copied illustrations. The vibe comes from color, type and spacing.
- **Appearance:** light and dark are both first-class.

## Rollout and verification

- **M0:** `Theme` plus `Card`, `Pill` and `CommandChip` in AppUI. The setup-check screen and the main window follow this CR.
- **M1–M4:** every new view uses `Theme` and these rules.
- **Verify:**
  - Light and dark snapshot PNGs for each new view.
  - A real run with Reduce Transparency both off and on.
