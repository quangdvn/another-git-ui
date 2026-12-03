# M7: the commit graph as the hub

Goal: open a repository and see at once where you are, what isn't pushed or pulled yet, and what's uncommitted, then jump anywhere in a long history. GitLens's Commit Graph does this inside the editor; this milestone brings it to the app, read-only.
Branches: `feat/graph-at-head`, `feat/graph-state`, `feat/graph-focus`, `feat/working-changes`, `feat/autolinks`. Skills: `git-cli`, `github-api`, `swift-app-conventions`.

## Why now

- **The comparison's top gap.** GitLens shows live state on every graph row (ahead/behind, unpushed, unpulled, change size), and a working-changes row per worktree. It jumps to HEAD, upstream or merge target, and focuses on a branch ([README](https://github.com/gitkraken/vscode-gitlens#readme), checked 2026-12-03). The app shows ahead/behind only inside Compare.
- **The QA run (2026-12-02):**
  - the graph opens at the newest commit of any branch, often `origin/main`, not at HEAD (F16);
  - a long history only pages forward (F19);
  - uncommitted changes show nowhere (F17).
- **Rivals.** GitKraken, Fork, Tower, Sublime Merge and Zed's Git Graph (2026-04) all show working changes in the graph. GitHub Desktop has no graph.
- **Cheap to read locally:**
  - `git for-each-ref` gives every branch's upstream and ahead/behind (`%(upstream:track)`) in one call;
  - `git status --porcelain=v2 --branch` gives the working tree's changes and HEAD's ahead/behind;
  - neither takes a lock with `GIT_OPTIONAL_LOCKS=0`.

## Steps

1. [x] Open at HEAD, and jump (F16, F19).
   - The graph opens with HEAD's row selected and scrolled into view, wherever it falls in the walk.
   - Jump targets: HEAD, its upstream, its merge base with the default branch, and any SHA, ref or date. They're reachable from a field in the graph and from ⌘K (M8).
   - The walk loads up to the target in the background, with progress, instead of the user paging.
   - Amended after measuring (2026-12-03, git/git with a commit-graph, warm medians):
     - paging there takes 2.5 s for 41 pages of 500 with `--skip`;
     - instead, one `rev-list --topo-order` finds the target's place (374 ms for the whole walk), then one `log` loads up to it (277 ms for 20,500 commits, 3.8 MB).
   - A date jumps to the newest commit made by the end of that day (`rev-list -1 --before`). Other text is a SHA or a ref (`rev-parse --verify`).
   → verify:
   - GitEngine tests: HEAD behind `origin/main`, a detached HEAD, a date between two commits;
   - on git/git, a jump to a commit 20,000 deep: measure, then set the bar;
   - a real run on this repo with `main` checked out behind a feature branch
   - Done 2026-12-03 (`feat/graph-at-head`):
     - **GitEngine:** `JumpTarget` (HEAD, upstream, merge base, a revision, or a date), `commit(for:in:)`, `position(of:in:)` and `defaultBranchName`.
       - A `yyyy-MM-dd` date means the end of that day.
       - A date wins over a ref with the same name; `<name>^{commit}` reaches the ref.
       - `position(of:in:)` streams `rev-list --topo-order` and stops at the commit.
     - **RepositoryStore:**
       - The first load reads HEAD before the rows show, so they show with it selected. Past the first page, it loads down to HEAD, plus 200 more.
       - `jump(to:)` does the same for any target.
       - A jump that finds nothing says why, with the fix as a command where there is one. A branch with no upstream gets `git push -u <remote> <branch>`, or `git branch --set-upstream-to=…` when the remote has it, quoted for a shell.
     - **RepositoryView:** "Jump…" (⌘J) in the header opens a panel with HEAD, Upstream, "Merge base with <default branch>" and a field. While a jump loads, the header says "Loading N commits…". ⌘K gets the same targets with M8.
     - **Tests:**
       - `JumpTests` covers:
         - HEAD three commits behind `origin/main`, with its upstream and merge base;
         - a detached HEAD;
         - a date between two commits, and one before the first;
         - an annotated tag, an unknown name, and `--all`;
         - which texts read as a date or a revision, and which are refused.
       - Store tests: HEAD 800 commits down opens selected, after one walk and one more `log`; jumps within the loaded pages, and to nothing; the two upstream fixes for a branch named `feat/$x`.
       - Snapshots `repository-jump-light` and `repository-jump-dark`.
     - **Live** (`GraphJumpLiveTests` on git/git, 86,479 commits, with a commit-graph, Release build):
       - git/git opens with its HEAD (`master`) 526 commits down, past the first page, in 0.27–0.34 s.
       - A jump 20,000 deep takes 0.69–0.74 s and leaves 20,201 rows. That's under the bar of 1 s, which optimized builds assert; a Debug build takes about 2 s.
     - **Scrolling after such a jump** (offscreen, two rows a step):
       - near the top: median 8.1 ms, p95 13.3 ms;
       - 20,000 rows down: median 9.4 ms, p95 23.4 ms.
       - So deep in a very long history some frames drop. A list that keeps only the rows near the view would fix that, if it matters.
     - **Real run** in the installed app, on this repository:
       - This branch, at the same commit as `main`, was checked out two commits behind a local branch. The graph opened with HEAD selected, on the third row.
       - Jump… with the first commit's SHA scrolled to the bottom and selected it.
       - Upstream showed "feat/graph-at-head isn't on origin yet, so it has no upstream", with `git push -u origin feat/graph-at-head` as a chip.
     - The full suite: 334 tests, zero warnings.
2. [x] State on every row.
   - Branch pills show ahead/behind against their upstream (`↑2 ↓1`), or that there's no upstream. The header's branch chip does too.
   - Commits on HEAD's branch that aren't on its upstream are marked unpushed; upstream commits not in HEAD are marked unpulled. Only HEAD's branch is computed.
   - Each row can show its change size (+/−), for visible rows only, from `git log --shortstat` per page. It's measured first, and dropped if it slows the first page.
   - Amended after measuring (2026-12-03, git/git with a commit-graph, warm medians):
     - **Ahead/behind:** every local branch's ahead/behind comes from one `for-each-ref refs/heads` with `%(upstream)` and `%(upstream:track,nobracket)`, run with `LC_ALL=C`. Apple Git 2.54 prints `ahead 2, behind 1` or `gone` in every locale, but builds with gettext translate it.
     - **Change size, not in the page:** in a 500-commit page it costs too much. With `--numstat -z` the page takes 179 ms, with `--shortstat` 239 ms, against 46 ms without, and the bar is 150 ms. `--shortstat` is translated prose anyway.
     - **Change size, after the rows show:** the visible rows get theirs from one `log --no-walk=unsorted --numstat -z --diff-merges=first-parent <ids>`. That's 45–52 ms for 40 rows, near the top or 30,000 deep. A merge compares with its first parent, as in the commit detail.
   → verify:
   - a fixture with ahead, behind, diverged and upstream-less branches;
   - snapshots, light and dark;
   - on git/git, the first page stays within roll-out 1's bar (≤ 150 ms median with a commit-graph)
   - Done 2026-12-03 (`feat/graph-state`):
     - **GitEngine:**
       - `branchTracking(in:)`: every branch's upstream and ahead/behind, from one `for-each-ref` under `LC_ALL=C`.
       - `headDivergence(in:)`: HEAD's unpushed and unpulled commits, from one `rev-list --left-right`, at most 10,000.
       - `changeSizes(of:in:)`: lines added and deleted, and files, against the first parent.
     - **RepositoryStore:**
       - Tracking and divergence are read together after the rows show, and again on every reload.
       - A row's size is asked for when it comes into view. Rows arriving about the same time (30 ms) are read together, up to 100 at once; a row that leaves the view first isn't read.
     - **Branch pills and the header's branch:**
       - `↑2 ↓1` when apart, nothing extra when in sync;
       - a crossed-out cloud without an upstream, and a cloud with an exclamation mark once the upstream is gone;
       - the tooltip and VoiceOver say it in words ("2 commits ahead of origin/main, 1 behind").
     - **Rows:**
       - unpushed commits get ↑ and unpulled ones ↓, with "Not pushed to origin/main yet" or "On origin/main, not pulled yet";
       - each row ends with "+12 −3", read as "12 lines added, 3 deleted", with its file count in the tooltip.
     - **Tests:**
       - `TrackingTests` on a fixture: ahead, behind, diverged, no upstream and a gone upstream; HEAD's unpushed and unpulled commits, and none on a branch without an upstream or a detached HEAD; change sizes with a rename, a binary file, a file name with a space and a merge; tracking lines parsed.
       - A store test: the marks, and the sizes read once for a row that stayed but not for one that left.
       - Snapshots `repository-state-light` and `repository-state-dark`.
     - **git/git** (with a commit-graph):
       - The first page doesn't change, since tracking and sizes come after it.
       - Tracking takes about 62 ms and divergence about 54 ms, run together.
       - Scrolling 2,227 rows, two at a time (Release): median 6.1 ms, p95 8.0 ms. With a mark, a size and a tracked pill on every row, the worst case: median 10.1 ms, p95 12.5 ms, within a frame.
     - **Real run** in the installed app, on this repository. After #106's squash merge, this branch tracked `origin/main` for the run.
       - The header showed "feat/graph-state ↑2 ↓1", with HEAD's row selected.
       - The two local commits had ↑; `origin/main`'s squash commit had ↓ ("On origin/main, not pulled yet").
       - Local `main` read "main ↓1".
       - Every row in view had its size, such as "+550 −18" and "+14 −1", the same as `git show --numstat`.
       - VoiceOver read "Current branch feat/graph-state, 2 commits ahead of origin/main, 1 behind, …, Not pushed, …".
     - The full suite: 340 tests, zero warnings.
3. [x] Focus: show all branches (today), only HEAD's branch, or one chosen branch with its upstream (`git log <ref> <upstream>`). It's set from the graph's toolbar and a branch pill's menu. Focus replaces GitLens's foldable lanes.
   - Amended: HEAD's branch comes with its upstream too, so step 2's unpulled commits stay in view.
   → verify: GitEngine tests per scope; a real run on this repo
   - Done 2026-12-03 (`feat/graph-focus`):
     - **GitEngine:**
       - `GraphScope` (`.all`, `.head` or `.branch(Ref)`) and `walk(_:in:)`, its revisions.
       - The upstream is read with `for-each-ref --format=%(upstream)`, matching the branch's full name: a pattern also matches the refs below it, and `<name>@{upstream}` fails when the remote has no fetch refspec. A gone upstream is left out.
       - `log(_:walk:)`, `position(of:in:walk:)` and dates in `commit(for:in:walk:)` take the walk.
     - **RepositoryStore:**
       - `focus(_:)` loads from the first page with the new walk, and the next pages and jumps keep to it.
       - A jump to a commit outside the focus brings every branch back, then lands.
       - A focused branch that's gone, such as one deleted in a terminal, falls back to every branch.
     - **Views:**
       - A Focus menu in the header offers All Branches, Current Branch (<name>), the local branches, and Remote Branches. It's neutral while every branch shows, and filled in the accent color while a focus filters the graph.
       - A row's menu offers "Focus on <branch>" for its branches, and "Show All Branches" while focused; VoiceOver gets them as the row's actions.
     - **Tests:**
       - `ScopeTests` on a fixture: each scope's walk and commits; nothing to walk for a deleted branch, a tag or an unborn HEAD; a detached HEAD; `feat` not matching `feat/x`'s upstream.
       - A store test: the focused walk, a jump outside it, and a gone branch.
       - The row menu's items, and snapshots `repository-focus-light` and `repository-focus-dark`.
     - **Real run** in the installed app, on this repository, with a local throwaway branch `test/m7-side` made from an older commit (deleted afterwards):
       - Focus ▸ test/m7-side showed its commit, then the older history only.
       - Jump… ▸ HEAD then brought All Branches back and selected HEAD.
       - Current Branch hid the side commit; All Branches brought it back.
       - A background right-click doesn't open SwiftUI context menus in Computer Use, so the row menu's items were checked by the test only.
     - The full suite: 346 tests, zero warnings.
4. [ ] Working changes, read-only (F17).
   - When the working tree is dirty, a "Working changes" row sits above HEAD's row, with the staged, unstaged and untracked counts.
   - Selecting it shows the staged and unstaged diffs, file by file, in the existing diff view (BF-02). Explain works on it, as on a commit.
   - It's read with `git status --porcelain=v2 -z` and `git diff [--cached]`, never taking `index.lock`, and refreshes with the repository watcher (BF-11).
   - Nothing can be staged or discarded here; that's M14, if approved.
   - Checked 2026-12-03: with `.git/index.lock` held, `status --porcelain=v2 -z` and both `diff`s still read, and the lock's time, size and content don't change.
   → verify:
   - a fixture with staged, unstaged, untracked, renamed and binary files;
   - while another process holds `index.lock`, the row still reads and the lock is untouched;
   - a real run while a file is being edited
5. [ ] Autolinks in commit subjects and messages (graph, commit detail, file history, blame).
   - `#123`, `GH-123`, `owner/repo#123`, commit SHAs and GitHub URLs become links. A PR opens in the app, an issue on GitHub.
   - A popover shows an issue's or PR's title and state. The lookups are batched per repository with GraphQL `issueOrPullRequest`, using the repository's account (CR-03).
   - Custom patterns, such as `ABC-123` and a tracker's URL template, come from Settings ▸ Autolinks. A repository's own autolinks (`GET /repos/{o}/{r}/autolinks`, admin only per the docs) are added where they're readable.
   - Checked 2026-12-03:
     - `Repository.issueOrPullRequest(number:)` batches as aliases for 1 point. A missing number comes back null with a `NOT_FOUND` error beside the others.
     - `/autolinks` answers 200 to an admin (`[]` on this repository) and 404 to anyone else, so a 404 just means none can be read.
   → verify:
   - parser tests: code spans, URLs, emails, `#` at the start of a line;
   - a popover snapshot;
   - a real run on this repo's commits, whose subjects end with `(#NN)`

## Done when

- Opening any linked repository shows HEAD selected, what's unpushed and unpulled, and the uncommitted changes.
- Any commit, ref or date is one jump away.
- References in commit messages open what they point to.

## Open questions

- Is a change size per row worth its cost on big repositories? Step 2 measures it first. Answered 2026-12-03: not in the page, but yes for the visible rows once they show (see step 2).
- Which custom autolinks does the owner need, such as a tracker's issue keys?
