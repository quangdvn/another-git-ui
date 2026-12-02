# CR-10: close the detail pane

Requested by the owner on 2026-12-03, with a screenshot of the repository view: "Also consider how to close the right menu of PR content, make sense right?" Status: open.

## Problem

- The right-hand pane stays open once something is selected: the pull request in the inbox, or the commit in a repository.
- Without a selection, it still takes at least 340 pt to say "Select a pull request" or "Select a commit".
- So the list or graph can never use the window's full width.

## Change

- **Closing.** The detail pane has a close button (`xmark`, "Close", Escape). Closing clears the selection, and the list or graph takes the whole width.
- **Nothing selected.** With no selection the pane isn't shown at all, instead of a "Select a …" placeholder.
- **Reopening.** Selecting a row opens the pane again at the width it had. The width is kept per screen (inbox, repository), across launches.
- **Where it applies.** The inbox and the repository view, for consistency. Compare and file or line history keep their two panes, because their list is meaningless without the detail.

## Steps

1. [ ] A shared split view for list and detail. It shows the detail side only when there's a selection, and keeps that side's width in `@AppStorage`. It replaces the `HSplitView` in `InboxSplitView` and `RepositoryView`, and keeps BF-05's minimum widths.
2. [ ] A close button in the pull request and commit detail headers, and Escape. Both clear the selection.

→ verify:
- A test: closing clears the selection.
- A real run (Computer Use):
  - Select, then close: the list is full width.
  - Select again: the pane opens at its earlier width, which survives a relaunch.
  - At the 902 pt window minimum nothing is cut off (BF-05).

## Done when

The detail pane is there when something is selected, and out of the way when it isn't.
