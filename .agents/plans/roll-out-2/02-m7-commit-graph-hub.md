# M7: the commit graph as the hub (DRAFT)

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

1. [ ] Open at HEAD, and jump (F16, F19).
   - The graph opens with HEAD's row selected and scrolled into view, wherever it falls in the walk.
   - Jump targets: HEAD, its upstream, its merge base with the default branch, and any SHA, ref or date. They're reachable from a field in the graph and from ⌘K (M8).
   - The walk loads up to the target in the background, with progress, instead of the user paging.
   → verify:
   - GitEngine tests: HEAD behind `origin/main`, a detached HEAD, a date between two commits;
   - on git/git, a jump to a commit 20,000 deep: measure, then set the bar;
   - a real run on this repo with `main` checked out behind a feature branch
2. [ ] State on every row.
   - Branch pills show ahead/behind against their upstream (`↑2 ↓1`), or that there's no upstream. The header's branch chip does too.
   - Commits on HEAD's branch that aren't on its upstream are marked unpushed; upstream commits not in HEAD are marked unpulled. Only HEAD's branch is computed.
   - Each row can show its change size (+/−), for visible rows only, from `git log --shortstat` per page. It's measured first, and dropped if it slows the first page.
   → verify:
   - a fixture with ahead, behind, diverged and upstream-less branches;
   - snapshots, light and dark;
   - on git/git, the first page stays within roll-out 1's bar (≤ 150 ms median with a commit-graph)
3. [ ] Focus: show all branches (today), only HEAD's branch, or one chosen branch with its upstream (`git log <ref> <upstream>`). It's set from the graph's toolbar and a branch pill's menu. Focus replaces GitLens's foldable lanes.
   → verify: GitEngine tests per scope; a real run on this repo
4. [ ] Working changes, read-only (F17).
   - When the working tree is dirty, a "Working changes" row sits above HEAD's row, with the staged, unstaged and untracked counts.
   - Selecting it shows the staged and unstaged diffs, file by file, in the existing diff view (BF-02). Explain works on it, as on a commit.
   - It's read with `git status --porcelain=v2 -z` and `git diff [--cached]`, never taking `index.lock`, and refreshes with the repository watcher (BF-11).
   - Nothing can be staged or discarded here; that's M14, if approved.
   → verify:
   - a fixture with staged, unstaged, untracked, renamed and binary files;
   - while another process holds `index.lock`, the row still reads and the lock is untouched;
   - a real run while a file is being edited
5. [ ] Autolinks in commit subjects and messages (graph, commit detail, file history, blame).
   - `#123`, `GH-123`, `owner/repo#123`, commit SHAs and GitHub URLs become links. A PR opens in the app, an issue on GitHub.
   - A popover shows an issue's or PR's title and state. The lookups are batched per repository with GraphQL `issueOrPullRequest`, using the repository's account (CR-03).
   - Custom patterns, such as `ABC-123` and a tracker's URL template, come from Settings ▸ Autolinks. A repository's own autolinks (`GET /repos/{o}/{r}/autolinks`, admin only per the docs) are added where they're readable.
   → verify:
   - parser tests: code spans, URLs, emails, `#` at the start of a line;
   - a popover snapshot;
   - a real run on this repo's commits, whose subjects end with `(#NN)`

## Done when

- Opening any linked repository shows HEAD selected, what's unpushed and unpulled, and the uncommitted changes.
- Any commit, ref or date is one jump away.
- References in commit messages open what they point to.

## Open questions

- Is a change size per row worth its cost on big repositories? Step 2 measures it first.
- Which custom autolinks does the owner need, such as a tracker's issue keys?
