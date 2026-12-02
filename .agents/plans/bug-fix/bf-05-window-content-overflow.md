# BF-05: the window cuts off its own content when narrow

Reported by the owner on 2026-12-02, with a screenshot; also QA finding F3. Status: fixed 2026-12-03 (`fix/window-layout`).

## Symptom

- At narrow window widths, the whole content is wider than the window and is cut off on both sides.
  - The sidebar's labels lose their start: "ts", "w-poc", "calculator".
  - The detail pane loses its right edge: the Unified/Split picker and the diff text.
- QA F3: in a repository, clicking commits with long subjects moved the graph/detail divider by itself (900 → 1091 pt), squeezing the commit detail to 420 pt.

## Cause

- **Inner minimums are larger than the window allows.** The content columns are `HSplitView`s whose sides have minimum widths:
  - the repository graph 380 + commit detail 420;
  - the inbox list 320 + PR detail 420;
  - file/line history 320 + 420, and Compare 320 + 420.

  With the sidebar (200–300 pt), that's up to 1,100 pt, but the window may shrink to 820 pt.
- **The outer split doesn't know them.** The `NavigationSplitView` isn't told the detail column's minimum, so it neither shrinks the sidebar nor stops the window: SwiftUI lays the content out wider than the window and centres it.
- **The divider moves because identity churns.** Each split's detail side is conditional or a transparent `Group` whose content gets a new `.id` on every selection. The split's second child keeps changing identity, so the split view lays itself out again and moves the divider.

## Steps

1. [x] Inner minimums of 260 pt (lists, graph) + 340 pt (details), which BF-01's reflowing headers handle.
2. [x] Each split's detail side is a stable container (`ZStack`) with the changing content inside, so the divider stays where the user put it.
3. [x] The detail column states its minimum (`navigationSplitViewColumnWidth(min: 601)`). The window's minimum width fits the *widest* sidebar plus that: 300 + 1 + 601 = 902 pt.
   - A first try at 842 pt (narrowest sidebar + content) still overflowed by 88 pt. The split view keeps a sidebar the user widened (289 pt) instead of shrinking it.
4. [x] The commit's changes bar never breaks its counts ("+71" / "9" at 340 pt, seen in the real run): the counts keep their width, and the label shortens to "25 files" when "25 files changed" doesn't fit.
5. [x] The pull request header fits a 340 pt pane. The real run showed its content 392 pt wide, cutting off Merge and the review pills. In the header's `HStack`, the repository name has priority, so it's sized after reserving the state pill's *minimum* (truncated, 27 pt). The pill then takes its ideal width (~50 pt), leaving the icon-only buttons less than they need. The state pill gets a fixed size, so what's reserved is what it takes.

→ verify: in a real run (Computer Use), at the window's minimum width every screen (inbox with a PR, repository with a commit, history, Compare) fits, with nothing cut off. Clicking several commits with long subjects leaves the divider where it was.

- Done 2026-12-03, in a real run of the installed Release build (Computer Use):
  - The window clamps at 902 pt, and its content is exactly 902 pt wide, with nothing cut off.
  - Inbox: a pull request with four header buttons (#41) fits its 340 pt pane. Its scroll area is 340 pt, where it was 392 pt before step 5, and the description renders in full.
  - Repository: the commit detail fits at 340 pt. Clicking three commits with long subjects leaves the divider at 561 pt.
  - Compare fits: the pickers, Swap, Done, the ahead/behind control and the 272 + 340 pt split.
  - File and line history weren't opened live: their context menu doesn't open through Computer Use. They use the same `SplitWidths` and stable `ZStack` as Compare.
- Tests that fail without their fix: `theChangesBarStaysOneRowWhenNarrow`, `fitsTheNarrowestDetailPane`.

## Done when

No window size cuts off content, and the graph/detail divider only moves when the user drags it.
