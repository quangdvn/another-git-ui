# CR-12: choose light or dark, from a small sidebar footer or Settings

Requested by the owner on 2026-12-03: "I need the feature to switch between dark and white theme as well as the default follows system settings, perhaps a small part in the bottom left, maybe a cogwheel to open settings, and put the theme switch in settings, OR we can switch directly from that bottom left part". Status: done 2026-12-03 (`feat/appearance`).

## Change

- **The setting.** Appearance is one of System (the default), Light and Dark (`SettingsKey.appearance`).
- **Where it applies.**
  - It sets the whole app's appearance (`NSApp.appearance`). That covers the main window, sheets, alerts, Settings, the menu-bar extra, and AppKit and web views: the diff text views and the PR description.
  - The `Theme` tokens are dynamic colours, so they follow.
- **Both of the owner's options.**
  - **Sidebar footer** (bottom left): a cogwheel that opens Settings (⌘, as before), and a three-way control (System ◐, Light ☀︎, Dark ☾) that switches at once. Each segment has a help tag and a VoiceOver label.
  - **Settings ▸ General:** the same three choices, with a line saying that System follows macOS.
- **Saved.** The choice is saved and applied at launch, before the window draws, so the window doesn't flash in the wrong appearance.
- **Transition** (the owner's follow-up, 2026-12-03: "add a small transition between light and dark").
  - Switching crossfades every open window from the old look to the new, over about 0.3 s.
  - Apple suggests a dissolve in place of motion, so Reduce Motion keeps it.

## Steps

1. [x] AppState: `SettingsKey.appearance`. AppUI: `Appearance` (system, light, dark), its `NSAppearance`, and one place that applies it at launch and on change.
2. [x] The sidebar footer (`safeAreaInset(edge: .bottom)`): the cogwheel and the three-way control.
3. [x] Settings: the Appearance picker in a General tab.
4. [x] The crossfade: a fade transition on each visible window's root layer, then the windows redraw in the same transaction. A switch that changes nothing does nothing, so the footer and Settings, which both watch the setting, don't apply it twice.

→ verify:
- A test: each choice maps to the right `NSAppearance` (nil for System), and the saved value is read back.
- A real run (Computer Use):
  - Light, then Dark, then System from the footer: the window dissolves into the new look rather than flashing, and System follows macOS.
  - The choice survives a relaunch.
  - Settings shows the same choice and changes it too.

- Done 2026-12-03:
  - Settings has no tabs, so the picker is the first section of its one page.
  - The sidebar's control is AppKit's segmented control, so each icon gets its own tooltip (BF-08).
- Evidence:
  - Tests:
    - `appearanceChoices`: each choice maps to its `NSAppearance`, and the saved value is read back;
    - `appearanceSwitchSegments`: per-icon tooltips, and a click picks the choice;
    - `switchingCrossfadesOpenWindows`: a switch adds a fade to each open window's frame layer, and a switch that changes nothing adds none;
    - `sidebarFooterRendersInLightAndDark`: snapshots of the footer.
  - A real run of the installed build (Computer Use):
    - **Footer.** Light, System and Dark each switched the whole window.
    - **Relaunch.** After two relaunches the app came back Dark.
    - **Settings.** It showed the footer's choice (Light), and choosing Dark there switched the main window and the footer.
  - The 0.3 s dissolve is too quick for a screenshot to catch; the test above checks that it's added.

## Done when

The app looks the way the owner chose, and that's one click away.
