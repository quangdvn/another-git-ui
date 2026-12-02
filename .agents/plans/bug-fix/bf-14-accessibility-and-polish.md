# BF-14: accessibility and polish from the QA run

Found in the QA run on 2026-12-02 (F9, F10, F12, F13, F14, F18, F20, F21, F23, F26), plus two seen since. Status: open.

## Findings and causes

- **Freshness**
  - F9: the inbox's "Updated … ago" is computed once, as a string, so it never changes while the screen is shown.
  - F10: the inbox refreshes only on an account switch, Refresh, or a notification about a new review request. Its checks and review states go stale.
- **Wrong text**
  - F12: blame's gutter shows "#3,335". `Text("#\(number)")` formats the number for the locale.
  - F26: adding a normal clone logs "added a worktree".
- **Accessibility**
  - F13a: every diff line has one action, "Comment on this line". It's there even in a commit's diff, where it does nothing. The history action (Show History of This Line) is mouse-only. QA saw no actions at all because its Computer Use tree doesn't list custom actions.
  - F13b: a diff file header is one button, with its Viewed checkbox nested inside it.
  - F13c: the worktree Remove… confirmation and the review's Finish popover expose no content to VoiceOver.
  - F13d: commit rows in file history and Compare have a tap gesture, but no button trait or action.
  - F13e: context menus list an extra untitled item in the accessibility tree, the same size as a real one. It was seen on repository rows and file headers in QA, and on CR-13's graph rows since. It isn't known yet whether it's drawn.
  - F13f: the inbox sidebar rows read their badge count ("2") as their title.
  - F14: decorative checkmarks on Setup's pills read as "Selected".
- **Controls**
  - F18: blame wraps long lines where the diff of the same file doesn't. To compare at the same width in the real run.
  - F20: in the merge sheet, Cancel looks as strong as the confirmation.
  - F21: Explain can't be cancelled. `SummaryStore.cancel()` exists, but the card offers no button.
  - F23: the review's Finish popover has an unlabelled text box and no Cancel.
- **Seen since QA:** at narrow widths, the commit's changes bar truncates its label to "23…".

## Steps

1. [ ] Freshness:
   - "Updated … ago" is a relative date `Text` that updates itself.
   - While the app is active, the inbox refreshes every 5 minutes.
2. [ ] Text: verbatim pull request numbers; the log wording.
3. [ ] Accessibility:
   - diff lines offer Comment only where commenting is possible, and get a history action wherever the menu offers one;
   - the Viewed checkbox becomes its own element;
   - labels for the Remove… confirmation and the Finish popover;
   - history and Compare rows become buttons with an action;
   - the sidebar rows' title and value;
   - decorative checkmarks hidden from VoiceOver.
4. [ ] F13e: check whether the extra item is drawn, with a screenshot of the open menu.
   - If it's drawn, remove whatever adds it.
   - If it isn't, note it as SwiftUI's and leave it.
5. [ ] Controls:
   - Cancel in the merge sheet becomes a plain secondary button;
   - Explain gets a Cancel button while it works;
   - the Finish popover gets a label, a placeholder and a Cancel button;
   - the changes bar keeps its full label, or its short one ("23 files"), never a truncated one;
   - F18 is checked at the same width, and blame matches the diff if they differ.

→ verify:
- Tests:
  - the gutter text is "#3335";
  - the relative date isn't a fixed string;
  - the periodic refresh is driven by an injected clock: a refresh after 5 minutes, none while inactive;
  - a snapshot of the changes bar at its narrowest width.
- A real run (Computer Use):
  - each accessibility item, checked in the accessibility tree;
  - the open menu's screenshot (F13e);
  - Cancel in Explain stops it;
  - the merge sheet and the Finish popover in light and dark.

## Done when

The QA run's polish and accessibility findings are fixed or, for F13e, explained.
