# BF-22: the "Working changes" row in the graph keeps old counts

Reported by the owner on 2026-12-05, while v0.7.0 was being prepared. Status: planned.

## What happened

In the installed Release build, on this repository's History tab:

1. The app was relaunched with 13 modified files and 2 untracked in the working tree. The row read "13 not staged · 2 untracked", which was right.
2. The changes were then committed and a branch switched. The row kept "13 not staged · 2 untracked" for 25 minutes, across reloads. `git status` said 1 untracked file.
3. The detail pane beside it said "1 file changed", "1 untracked", and the log said `working changes: loaded staged=0 unstaged=0 untracked=1`.
4. An untracked probe file was added in the repository: the pane went to "2 untracked" within a second, and the row still said 13 and 2. The probe file was deleted afterwards.

M7 step 4's real run recorded the row following live edits ("1 staged, 2 not staged, 1 untracked, with no reload"), so something since then broke it.

## Cause (not found yet; step 1)

- Not the store: the pane reads `store.working.status` and shows the new counts, so `RepositoriesStore.working` is right and only the row isn't redrawn.
- The row is built in `RepositoryView.graph`, inside the lazy `ForEach(store.rows)` closure, which reads `store.working`. Row views of rows that didn't change may not be built again, and nothing tells them `working` did. This is a guess until step 1 confirms it.
- It has nothing to do with M9 step 6's changes, which don't touch this view. Which change broke it (M8's tabs, the row's `onAppear`, …) is to be read from the history if it's cheap.

## Fix

1. Reproduce it for good: the installed app, a probe file, a screenshot of the row before and after. Find the smallest change that makes the row follow `store.working`.
2. Likely shape: the row, and HEAD's row with its dashed line (`workingLine`), read `store.working` in the `body` of a small view of their own, which `@Observable` tracks, rather than in the lazy closure.
3. Keep it to this: no other row's look changes.

## Verify

- A test that fails first, if one can be made: a hosted `RepositoryView` can't be read for accessibility under `swift test`, so a snapshot or the store's `working` before and after, whichever shows the row.
- The real run, which is the proof: with the probe file added, committed and removed, the row's counts follow within a second, and the line from the row to HEAD matches. Screenshots before and after in the plan.
- The full suite and zero warnings.
