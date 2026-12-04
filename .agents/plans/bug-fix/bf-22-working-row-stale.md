# BF-22: the "Working changes" row in the graph keeps old counts

Reported by the owner on 2026-12-05, while v0.7.0 was being prepared. Status: fixed (`fix/working-row-stale`).

## What happened

In the installed Release build, on this repository's History tab:

1. The app was relaunched with 13 modified files and 2 untracked in the working tree. The row read "13 not staged · 2 untracked", which was right.
2. The changes were then committed and a branch switched. The row kept "13 not staged · 2 untracked" for 25 minutes, across reloads. `git status` said 1 untracked file.
3. The detail pane beside it said "1 file changed", "1 untracked", and the log said `working changes: loaded staged=0 unstaged=0 untracked=1`.
4. An untracked probe file was added in the repository: the pane went to "2 untracked" within a second, and the row still said 13 and 2. The probe file was deleted afterwards.

M7 step 4's real run recorded the row following live edits ("1 staged, 2 not staged, 1 untracked, with no reload"), so something since then broke it.

## Cause (found 2026-12-05)

- Not the store: `RepositoryStore.working` is right through a commit and later edits (a store test, `theWorkingRowFollowsEditsAfterACommitMovesHead`, passes on `main`).
- It needs a commit, or anything else that moves HEAD, while the graph is shown. The graph reloads, and `loadOnce` places the working row, above the new HEAD, with the status it had before (`placeWorkingRow()`); the fresh status is read a moment later. The row, built in the lazy `ForEach` closure with `working` handed in, kept the old counts, and no later change reached it.
- Not what the first guess said: leaving the repository for a pull request and coming back is fine, and so is an edit while the graph is shown, as long as HEAD hasn't moved. On the unfixed `main` build: an untracked file added: right; an empty commit: right; the next file removed: **wrong**; the commit undone: right again (the reload built a new row).
- A first fix, moving the row and HEAD's row into a view that reads `store.working` in its own body (`GraphRowSlot`), looked right in a simple probe but did **not** fix the sequence above (same A/B run). It was dropped.
- Nothing to do with M9 step 6's changes.

## Fix

The working changes' row is a small view of its own (`LiveWorkingRow`) that reads `store.working` in its `body`, so it shows the store's counts however it came to be built. Nothing else in the graph changes.

## Verify (all done 2026-12-05)

- The hosted test `WorkingRowLiveTests.theRowFollowsTheWorkingTreeAfterACommitMovesHead`: a real `RepositoryView` in an offscreen window, a fake git whose HEAD and status change, and the rendered images compared after the commit and after the edit. It **fails on `main`** ("edited != committed") and passes with the fix; the images read "1 untracked", then "2 untracked".
- The same sequence in the installed Release build, `git status` beside the row:
  - unfixed `main`: after the empty commit, one probe file removed: git says 1 untracked, the row says "1 not staged · 2 untracked";
  - fixed: after the empty commit, git says 2 untracked and 2 modified, the row "2 not staged · 2 untracked"; after the last probe is removed, git says 1 untracked, the row "2 not staged · 1 untracked". The probe files and the empty commit (`git reset --soft`) were undone.
- The full suite: 555 tests, zero warnings.
