# CR-15: an icon for the app

Asked by the owner on 2026-12-03: "If you can come up with some original Artwork and reflect in the icon, it would be grateful for me, use computer use as much as you need". Status: done 2026-12-03 (`feat/app-icon`).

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

1. [x] Draw the layers as SVG, and make `App/AppIcon.icon` from them.
   - As built, on Icon Composer's 1024 pt canvas:
     - HEAD at (512, 312): a dot of radius 62 inside a ring of radius 142 and width 46;
     - lanes 76 wide, to commits of radius 74 at (296, 772) and (728, 772);
     - the crossbar at y 590, 64 wide, in the blue lane's color.
   - Two groups, front first, as `icon.json` lists them: the commits (translucency 0.05, so they read as solid) over the lanes (translucency 0.2). Both use glass, highlights, and shadows in the layers' own colors.
2. [x] Check every appearance: default, dark, clear and tinted, in light and dark. Use `ictool` renders, at 1024 px and at 32 and 16 px, and Icon Composer's window, through Computer Use.
   - Amended while implementing: Icon Composer's window opens on a license agreement the first time. Accepting it is the owner's call, so it was quit without an answer, and the check used `ictool` only. `ictool` is Icon Composer's own renderer.
3. [x] Wire it up in `project.yml`, and build.

→ verify:
- The build has zero warnings, including the asset catalog compiler's. `Info.plist` names the icon, and `Assets.car` holds it.
- A real run of the installed build, in light and dark: Finder's Applications folder, the Dock and the About window show the icon.

- Evidence:
  - **Renders.** `ictool … --platform macOS --rendition Default|Dark|ClearLight|ClearDark|TintedLight|TintedDark`, at 1024, 64, 32 and 16 px.
    - Each appearance reads as the A.
    - At 16 px, it reads as a terracotta ring on a blue and terracotta A.
  - **Build.**
    - Debug and Release (`install`) built with no warnings or errors. `actool` compiled `App/AppIcon.icon` with `--app-icon AppIcon`.
    - The built `Info.plist` has `CFBundleIconName` and `CFBundleIconFile` = `AppIcon`.
    - `Resources/` holds `AppIcon.icns` (57 KB) and `Assets.car` (2 MB).
    - `assetutil --info Assets.car` lists the icon stack for the `NSAppearanceNameAqua`, `NSAppearanceNameDarkAqua` and `ISAppearanceTintable` appearances, its seven vector layers and two gradients, and images from 16 to 1024 px.
  - **A real run of the installed Release build, 2026-12-03.** The Mac was in Dark mode with the Default icon style, where macOS shows an icon's default variant.
    - Finder (Computer Use): the Applications list, and Get Info's title bar, header and 128 pt preview, show the icon.
    - The Dock: Computer Use can't capture it. `NSRunningApplication.icon` of the running app, the image the Dock is given, drew the icon at 1024 px with macOS's own margin. Its layers are in the same order as in the `ictool` renders.
    - The About window wasn't opened: Computer Use doesn't reach the menu bar here. It shows the same bundle icon.
    - The dark, clear and tinted icon styles are a system setting, left as it was. Their look is checked by the `ictool` renders.

## Done when

The app has its own icon wherever macOS shows one, in every appearance.
