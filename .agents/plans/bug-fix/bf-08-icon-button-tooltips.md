# BF-08: icon-only buttons must explain themselves on hover

Reported by the owner on 2026-12-03, with a screenshot of the commit detail's two icon buttons: "those buttons or any other buttons in the app, if there are no explicit text, should display a text box explaining the feature while hovering right?" Status: fixed 2026-12-03 (`fix/icon-button-tooltips`), and confirmed by the owner. A follow-up makes tooltips appear sooner (below).

## Findings

- Yes: every control that shows only an icon needs a tooltip saying what it does, plus its shortcut if it has one.
- The two buttons in the screenshot (Explain, Open on GitHub) already have one; their accessibility help carries it.
- But AppKit shows tooltips only while the app is active. The owner usually has another app in front, such as the editor, while looking at Another Git UI, so no tooltip appears.
- Some icon-only controls have no tooltip of their own: the three segments of the sidebar's appearance control, which share one. Some tooltips only repeat the label ("Open on GitHub") instead of saying what will happen.

## Steps

1. [x] The app's windows show tooltips while another app is in front (`allowsToolTipsWhenApplicationIsInactive`).
2. [x] Audit every icon-only control and give each a tooltip that says what it does and what it acts on, plus its shortcut if it has one. This covers headers, rows, the sidebar, the toolbar, sheets and the diff.
3. [x] The appearance control: one tooltip per segment ("Follow macOS", "Light", "Dark").

→ verify:
- A test hosts the commit and pull request headers at their narrowest (icon-only) and the sidebar footer. Every button they expose to accessibility has non-empty help, which is the text the tooltip shows.
- A real run: the main window reports that it shows tooltips while inactive. The owner confirms that hovering the commit buttons shows them, with the editor in front.

- Done 2026-12-03:
  - The per-segment tooltips of step 3 came with CR-12's control (`feat/appearance`).
  - The sidebar row's path tooltip covered the pin button, so it moved onto the repository's name. The pin's tooltip now says what a click does: "Unpin, moving it back to its group" or "Pin to the top of the sidebar".
  - The planned test can't read accessibility help: SwiftUI builds no accessibility elements in the test process (skill `xcode-build-test`). The real run's accessibility tree is the check instead.
- Evidence:
  - `windowsShowTooltipsWhileInactive`: a window hosting `ToolTipsWhenInactive` shows tooltips while inactive, and one without it doesn't.
  - A real run of the installed build (Computer Use): every icon-only control on screen had help in the accessibility tree:
    - the pin ("Unpin, moving it back to its group");
    - Explain and Open on GitHub ("Open this commit on GitHub");
    - Settings ("Settings (⌘,)") and the three appearance icons;
    - the toolbar's Go to…, account and Refresh;
    - Compare…;
    - CR-10's pane buttons and edge buttons.
  - Still to come: the owner's hover check with the editor in front.
  - The owner's check, 2026-12-03: "Yes it appears, but it would be nice to have it displayed a bit quicker".

## Follow-up: sooner

Asked by the owner on 2026-12-03, after the hover check. Status: open.

- macOS shows a tooltip once the pointer has rested on a control for a while: `NSInitialToolTipDelay`. Measured on macOS 27.2, AppKit's tooltip manager waits 1.5 s by default. It reads the default once, when it's created, on first use.
- The app registers 500 ms for itself at launch, before any window, in the registration domain:
  - it changes only this app's tooltips;
  - a delay the user sets with `defaults write`, for every app or for this one, still wins.
- They stay the system's tooltips, with the same look, placement and VoiceOver help. Custom tooltips would mean replacing every `.help`.

4. [x] Register `NSInitialToolTipDelay` as 500 ms at launch.

- Evidence:
  - AppKit's tooltip manager (`NSToolTipManager`, read in a scratch process on macOS 27.2) waits 1.5 s by default. It waits 0.5 s once 500 ms is registered before its first use.
  - The composition root registers it before any window exists. The app builds with zero warnings.
  - Still to come: the owner's hover check.

→ verify:
- A real run: hovering an icon-only control shows its tooltip after about half a second, with the app in front and with another app in front.
- Computer Use can't move the pointer without clicking, so the owner makes the hover check.

## Done when

Hovering any icon-only control, in front or not, says what it does.
