# BF-11: the repository view goes stale

Found in the QA run on 2026-12-02 (F2, F4). Status: open.

## Symptom

- After branches were switched and fetched in a terminal, the repository header still showed the old branch, and the graph showed deleted refs and an old origin/main.
- Selecting the repository again didn't reload it; only Refresh (⌘R) did. The worktree count stayed stale too.
- F4: pressing Done in a file history or a blame put the graph back at the top, while the detail still showed the selected commit.

## Cause

- `AppModel` keeps one `RepositoryStore` per repository while the app runs. `RepositoryView` loads it only when `info == nil`, that is, the first time.
- Nothing watches the repository, so changes made outside the app don't reach it.
- F4: the graph is rebuilt when a history or blame closes, and nothing scrolled it back to the selection. CR-10 fixed this on `feat/focus-panes`: the graph scrolls to the selected commit when it appears. Here it only needs checking.

## Steps

1. [ ] GitEngine: a watcher for what changes the view (FSEvents, file events).
   - It watches the git directory and, for a linked worktree, the common directory (`git rev-parse --git-common-dir`).
   - It reports changes to `HEAD`, `packed-refs`, `refs/` and `worktrees/`, debounced.
   - It ignores `objects/`, `index`, `FETCH_HEAD`, `logs/` and lock files: staging, an object write or a bare fetch of nothing new doesn't change what the view shows.
2. [ ] AppState: each repository store starts its watcher after its first load.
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

## Done when

The repository view shows what git has now, without Refresh.
