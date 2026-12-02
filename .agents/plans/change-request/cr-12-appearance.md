# CR-12: choose light or dark, from a small sidebar footer or Settings

Requested by the owner on 2026-12-03: "I need the feature to switch between dark and white theme as well as the default follows system settings, perhaps a small part in the bottom left, maybe a cogwheel to open settings, and put the theme switch in settings, OR we can switch directly from that bottom left part". Status: open.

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

1. [ ] AppState: `SettingsKey.appearance`. AppUI: `Appearance` (system, light, dark), its `NSAppearance`, and one place that applies it at launch and on change.
2. [ ] The sidebar footer (`safeAreaInset(edge: .bottom)`): the cogwheel and the three-way control.
3. [ ] Settings: the Appearance picker in a General tab.
4. [ ] The crossfade: a fade transition on each visible window's root layer, then the windows redraw in the same transaction. A switch that changes nothing does nothing, so the footer and Settings, which both watch the setting, don't apply it twice.

→ verify:
- A test: each choice maps to the right `NSAppearance` (nil for System), and the saved value is read back.
- A real run (Computer Use):
  - Light, then Dark, then System from the footer: the window dissolves into the new look rather than flashing, and System follows macOS.
  - The choice survives a relaunch.
  - Settings shows the same choice and changes it too.

## Done when

The app looks the way the owner chose, and that's one click away.
