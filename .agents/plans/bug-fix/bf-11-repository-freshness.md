# BF-11: the repository view goes stale

Found in the QA run on 2026-12-02 (F2, F4). Status: fixed 2026-12-03 (`fix/repository-freshness`).

## Symptom

- After branches were switched and fetched in a terminal, the repository header still showed the old branch, and the graph showed deleted refs and an old origin/main.
- Selecting the repository again didn't reload it; only Refresh (⌘R) did. The worktree count stayed stale too.
- F4: pressing Done in a file history or a blame put the graph back at the top, while the detail still showed the selected commit.

## Cause

- `AppModel` keeps one `RepositoryStore` per repository while the app runs. `RepositoryView` loads it only when `info == nil`, that is, the first time.
- Nothing watches the repository, so changes made outside the app don't reach it.
- F4: the graph is rebuilt when a history or blame closes, and nothing scrolled it back to the selection. CR-10 fixed this on `feat/focus-panes`: the graph scrolls to the selected commit when it appears. Here it only needs checking.

## Steps

1. [x] GitEngine: a watcher for what changes the view (FSEvents, file events).
   - It watches the git directory and, for a linked worktree, the common directory (`git rev-parse --git-common-dir`).
   - It reports changes to `HEAD`, `packed-refs`, `refs/` and `worktrees/`, debounced.
   - It ignores `objects/`, `index`, `FETCH_HEAD`, `logs/` and lock files: staging, an object write or a bare fetch of nothing new doesn't change what the view shows.
2. [x] AppState: each repository store starts its watcher after its first load.
   - While the repository is shown, a change reloads it.
   - While it isn't shown, a change marks it stale, and it reloads when shown again.
   - A reload keeps the selected commit while it still exists.

→ verify:
- Tests on real temporary repositories:
  - the watcher reports a commit, a branch switch, a new branch and a `git worktree add`;
  - it stays quiet for `git add` (index only).
- A store test: a change while hidden marks the store stale, and showing it reloads it once.
- A real run:
  - switching branches in a terminal updates the header and the graph within about a second, with no ⌘R;
  - a fetch shows the new remote refs;
  - a worktree added in a terminal shows in the worktrees menu;
  - Done from a history or blame leaves the graph at the selected commit (F4, CR-10).

- Evidence:
  - `RepositoryWatcherTests`, on a real repository: a commit, a new branch, a switch and a worktree added are each reported, and staging isn't; which paths matter; a linked worktree's two directories.
  - `RepositoriesStoreTests`: a change while hidden reloads once when shown, and at once while shown; a reload keeps the 1,000 commits loaded.
  - A real run of the installed build (Computer Use), 2026-12-03, on a throwaway clone of this repository, with no ⌘R:
    - `git switch -c` in a terminal: the log says `repository: changed; reloading` 0.5 s later, and the header shows the new branch (with CR-13's "Not on GitHub");
    - a commit and a `git worktree add` from the terminal, within one debounce: one reload, and the commit heads the graph (77 → 78 commits). The worktree on its own is covered by the watcher test;
    - a fetch from another remote: its branches show as pills on their commits;
    - the plan expected the new worktree in the worktrees menu, but that menu lists only the app's own pull request worktrees (M3), so a terminal's worktree doesn't show there by design;
    - Done from a file history: the graph is back at the selected commit, at y = 762 in the window, not at the top (F4).

## Done when

The repository view shows what git has now, without Refresh.
