# CR-15: an icon for the app

Asked by the owner on 2026-12-03: "If you can come up with some original Artwork and reflect in the icon, it would be grateful for me, use computer use as much as you need". Status: open.

Today the app has no icon. Finder, the Dock and the About window show macOS's generic one: `Info.plist` names no icon, and `Assets.xcassets` holds only the accent color.

## Design

- **The letter A, drawn as the app's commit graph.**
  - The apex is HEAD: a terracotta commit inside a ring of the strong accent, as the graph draws HEAD.
  - The legs are two lanes, in the graph's first two lane colors, terracotta and blue. Each ends in a commit.
  - The crossbar is an edge between the two lanes.
- **Colors from the Theme tokens.** Accent `#D97757`, strong accent `#C6613F` and info `#6A9BCC`, on ivory (`#FAF9F5`) in light and warm near-black (`#30302E` to `#1F1E1D`) in dark.
- **Original artwork,** under the project's MIT license. No Git, GitHub or Anthropic marks.
- **Made for macOS 26.** It's an Icon Composer document, `App/AppIcon.icon`:
  - the shapes are SVG layers in a few groups, so macOS adds the Liquid Glass light and depth, and makes the clear and tinted variants;
  - the background is the document's fill, with a fill of its own for dark.
- **Legible when small.** Strokes and commits are thick enough to read at 32 px, and the A still reads at 16 px.
- **Wired up** with `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon` in `project.yml`. XcodeGen already takes a `.icon` folder in the synced `App/` folder as an Icon Composer document.
- **Left out.** The menu bar keeps its symbol: macOS expects a template image there.

## Steps

1. [ ] Draw the layers as SVG, and make `App/AppIcon.icon` from them.
2. [ ] Check every appearance: default, dark, clear and tinted, in light and dark. Use `ictool` renders, at 1024 px and at 32 and 16 px, and Icon Composer's window, through Computer Use.
3. [ ] Wire it up in `project.yml`, and build.

→ verify:
- The build has zero warnings, including the asset catalog compiler's. `Info.plist` names the icon, and `Assets.car` holds it.
- A real run of the installed build, in light and dark: Finder's Applications folder, the Dock and the About window show the icon.

## Done when

The app has its own icon wherever macOS shows one, in every appearance.
