# BF-08: icon-only buttons must explain themselves on hover

Reported by the owner on 2026-12-03, with a screenshot of the commit detail's two icon buttons: "those buttons or any other buttons in the app, if there are no explicit text, should display a text box explaining the feature while hovering right?" Status: open.

## Findings

- Yes: every control that shows only an icon needs a tooltip saying what it does, plus its shortcut if it has one.
- The two buttons in the screenshot (Explain, Open on GitHub) already have one; their accessibility help carries it.
- But AppKit shows tooltips only while the app is active. The owner usually has another app in front, such as the editor, while looking at Another Git UI, so no tooltip appears.
- Some icon-only controls have no tooltip of their own: the three segments of the sidebar's appearance control, which share one. Some tooltips only repeat the label ("Open on GitHub") instead of saying what will happen.

## Steps

1. [ ] The app's windows show tooltips while another app is in front (`allowsToolTipsWhenApplicationIsInactive`).
2. [ ] Audit every icon-only control and give each a tooltip that says what it does and what it acts on, plus its shortcut if it has one. This covers headers, rows, the sidebar, the toolbar, sheets and the diff.
3. [ ] The appearance control: one tooltip per segment ("Follow macOS", "Light", "Dark").

→ verify:
- A test hosts the commit and pull request headers at their narrowest (icon-only) and the sidebar footer. Every button they expose to accessibility has non-empty help, which is the text the tooltip shows.
- A real run: the main window reports that it shows tooltips while inactive. The owner confirms that hovering the commit buttons shows them, with the editor in front.

## Done when

Hovering any icon-only control, in front or not, says what it does.
