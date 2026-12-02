# CR-10: close either pane to focus on the other

Requested by the owner on 2026-12-03: "consider how to close the right menu of PR content". Amended the same day: "not just close detail pane (right pane), I want to be able to close either left (branch pane) or right (PR detail pane), so that I can focus on either of them". Status: done 2026-12-03 (`feat/focus-panes`).

## Problem

- Each content screen is a list beside a detail:
  - the inbox: pull requests, then the pull request;
  - the repository: the commit graph, then the commit;
  - file and line history;
  - Compare.
- Both panes are always shown. The detail can't be put away to scan the list at full width, and the list can't be put away to read a commit or pull request at full width.

## Change

- **Focus.** Each of these screens shows both panes, only the list, or only the detail.
  - **Hiding.** The detail's header has two buttons, each hiding one side and giving the other the full width:
    - ⤢ hides the list. While the list is hidden it turns into ⤡, which brings the list back.
    - × closes the detail.
    - Both sit on the detail because the commit graph, file history and Compare lists have no header of their own. (Amended while implementing; the first draft put a "hide list" button in the list's header.)
  - **Bringing back.** A hidden pane leaves a slim button at that edge, "Show list" or "Show detail". Each control has a tooltip (BF-08).
  - **Menu.** View ▸ Show List and Detail (⌥⌘0), Focus on List (⌥⌘1) and Focus on Detail (⌥⌘2) act on the screen in front.
- **Selection.** Hiding a pane keeps the selection. With the detail hidden, double-clicking a row or pressing Return opens the detail beside the list again.
- **Remembered.** Each kind of screen keeps its own focus across launches.
- **Widths.**
  - With both panes shown, BF-05's minimum widths still hold.
  - A pane on its own takes the whole content width, and the divider keeps its place for when both come back.
- The first version of this CR also hid the detail when nothing was selected. That goes: panes appear and disappear only when the owner asks.

## Steps

1. [x] AppUI: `FocusSplit`, one list-and-detail split with the three layouts.
   - Each screen's layout is saved in `@AppStorage`, under `SettingsKey.paneFocus` and `SettingsKey.paneListWidth`.
   - It replaces the split views in `InboxSplitView`, `RepositoryView`, `ScopedHistoryView` and `CompareView`, keeping `SplitWidths` and the stable detail side (BF-05).
2. [x] The pane controls:
   - ⤢/⤡ and × in the detail's header, and the edge buttons that bring a pane back, each with a tooltip;
   - double-click or Return reopens the detail.
3. [x] The View menu commands, through a focused scene value, so they act on the screen in front.

→ verify:
- A test: each layout shows the right panes, and the choice is saved per kind of screen.
- A real run (Computer Use):
  - In the repository view: close the commit detail, and the graph takes the full width; bring it back. Hide the graph, and the commit takes the full width; bring it back.
  - The same in the inbox.
  - The choice survives a relaunch, and the menu shortcuts work.
  - Nothing is cut off at the 902 pt minimum (BF-05).

- Done 2026-12-03:
  - A hidden pane leaves the view tree. Parked offscreen instead, AppKit views in it (tables, diff text views, the web view) would draw past the split's edges. The selection lives in each screen, and the graph scrolls back to the selected commit.
  - Each change is logged as `panes: <screen> shows <focus>`.
- Evidence:
  - `FocusSplitTests`:
    - the divider keeps both minimums;
    - each kind of screen opens with its saved panes, and the detail's buttons change and save only its own;
    - snapshots of the three layouts, light and dark.
  - A real run of the installed build (Computer Use):
    - **Repository.** × closed the commit detail, and the graph took the full width. Double-clicking a row brought the detail back with that commit. ⤢ hid the graph, and the edge button brought it back.
    - **Inbox** (My pull requests). ⌥⌘1 hid the pull request; double-clicking #40, and Return, brought it back.
    - **Menu shortcuts.** ⌥⌘0, ⌥⌘1 and ⌥⌘2 switched the screen in front.
    - **Relaunch.** The inbox reopened list only, and the repository detail only.
    - **Divider.** Dragging it took the list from 464 to 344 pt, which was saved; dragging further stopped at 260 pt.
    - **902 pt window.** The list took 260 pt and the detail 352 pt. Nothing was cut off in any of the three layouts.
  - Found in the run and fixed: the edge button's background spread into the safe area under the sidebar and the toolbar (its accessibility frame was 305 pt wide). It now stays 16 pt wide.

## Done when

Either pane goes away with one click and comes back with one click.
