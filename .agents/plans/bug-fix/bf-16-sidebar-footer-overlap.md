# BF-16: the sidebar's last rows show through its footer

Found in a real run on 2026-12-03. Status: fixed 2026-12-03 (`fix/sidebar-footer-overlap`).

## Symptom

- With every account group open, the sidebar's list is taller than the window. Its last rows, "GitHub CLI" and "Setup", are drawn under the footer's Settings button and appearance switch, so text and controls overlap.
- Scrolling to the end shows the rows above the footer: the overlap is only where rows scroll under it.

## Cause

- CR-12 attached the footer with `.safeAreaInset(edge: .bottom)`. That keeps the list's end clear of it, but the footer has no background, and nothing fades the rows that scroll under it.
- macOS 26 has `.safeAreaBar(edge:)` for this: a custom bar that gets the system's scroll edge effect, the same soft fade the toolbar has.

## Steps

1. [x] The footer is a `.safeAreaBar(edge: .bottom)`, so rows passing under it fade as they do under the toolbar. It keeps its look, size and controls.

→ verify:
- A real run in a short window with every group open: the rows under the footer fade behind it instead of crossing its controls, in light and dark, and the last row still scrolls clear of it.

- Evidence: a real run of the installed build (Computer Use), 2026-12-03, with every group open in a 773 pt window:
  - dark: the "GitHub CLI" heading fades under the footer, and the Setup row no longer draws across its Settings button and appearance switch (it did, in a screenshot of the build before);
  - at the end of the list, Setup sits whole above the footer, and the top rows fade under the toolbar instead;
  - light: the same fade under the footer. The owner's Dark setting was restored afterwards.

## Done when

The footer's controls never sit on top of readable sidebar text.
