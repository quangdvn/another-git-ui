# M3: GitLens-style history

Goal: for local clones, show a commit graph, file and line history, and a blame heatmap. Fall back to GitHub data when there's no clone, and support "check out PR in a worktree".
Branches (one PR per feature): `feat/repositories` (steps 1–2), then `feat/commit-graph` (3), `feat/commit-detail` (4), `feat/file-history` (5), `feat/blame` (6), `feat/compare` (7), `feat/remote-history` (8), `feat/pr-worktree` (9–10). Skills: `git-cli`, `github-api`, `swift-app-conventions`.

## Steps

1. [x] Repositories: add a local repo via `NSOpenPanel` or drag & drop and validate it with `rev-parse`. Map it to its GitHub remote (`git remote -v` gives owner/name per host), and save the paths in the cache.
   - Done 2026-12-02 (`feat/repositories`):
     - Ways to add a repository: **Add Repository…** in the sidebar (⌘O, a SwiftUI `fileImporter`), dropping a folder on the sidebar, or dropping it on the Dock icon / `open -a` (a Viewer document type for folders, rank Alternate).
     - The paths are saved as JSON in UserDefaults.
     - Remotes come from `config -z --get-regexp`. SSH aliases resolve through `ssh -G`, and `ssh.github.com` is normalized to github.com.
     - Real run: this repo (SHA-256, origin `git@me-github:…`) loaded with `remote=github.com`, 14 commits in 67 ms.
2. [x] `GitEngine` log stream: page through `git log --topo-order -z` (recipe in the skill) into `Commit` records, with refs taken from `%D`.
   → verify: fixture repos in tests; on a treeless clone of git/git in a temp dir, the first page loads in ≤ 150 ms
   - Done 2026-12-02:
     - Fixture tests cover merges and refs, topological order, paging, SHA-256, an empty repo, a detached HEAD, a bare repo via `--git-dir`, unicode paths, a non-repo, URL parsing, and SSH aliases.
     - The walk covers `--branches --remotes`, plus `HEAD` when detached. Tags come only from `%D`, since walking them costs ~110 ms.
     - git/git treeless clone (86,479 commits): with a commit-graph, the first page takes a median of 73 ms (`AGUI_GIT_PERF_REPO`). In the app, a cold first open takes ~200 ms, because the first touch after idle is 2–3× slower.
     - Without a commit-graph, the topological walk alone takes ~0.8 s. Step 10's Optimize action fixes that.
3. [x] Graph layout:
   - Assign lanes over the topo-ordered commits, tracking each active lane by the SHA it expects next.
   - The first parent keeps the lane; other parents take free lanes.
   - Draw rows with `Canvas` in a virtualized list.
   → verify: layout unit tests (linear, branch/merge, octopus, criss-cross); snapshot PNG
   - Done 2026-12-02 (`feat/commit-graph`):
     - `GitEngine.GraphLayout` continues across pages. A parent that a lane already waits for reuses that lane.
     - Lanes from 12 on share one dashed overflow column. git/git keeps 106–129 lanes open on `master` and 279 with its remotes, because its topics fork from old commits.
     - Laying out 1,000 rows takes 3 ms in release and 83 ms in debug, off the main actor.
     - Rows are 44 pt high in a `LazyVStack` rather than a `List`, so the lines join between rows.
     - Verified with the four layout cases, overflow folding, paging, a connectivity check on real `git log` output (fixture, and 1,000 rows of git/git), and light and dark snapshots.
     - Real run: this repo `columns=2`, git/git `columns=13`.
4. [x] Commit detail: metadata, changed files and diff, reusing the M2 diff view.
   - Done 2026-12-02 (`feat/commit-detail`):
     - `Git.detail(of:in:)` compares a commit with its first parent (a root commit with `--root`), running `show -s`, `diff-tree --name-status -z` and `diff-tree -p` at once.
     - Patches over 8 MB list their files without diffs. A merge with no changes against its first parent says so.
     - The pane sits beside the history (`HSplitView`). The newest commit is selected on open, and ↑/↓ move through the commits.
     - It reuses `DiffRows` with syntax colors and the unified/split switch, and offers "Open on GitHub" when the repository has a GitHub remote.
     - Verified with fixture tests (rename with edits, delete, a path with a space, a binary file, CRLF, message body and committer, a merge, a root commit, the size limit) and light and dark snapshots.
     - Real run: this repo's newest commit, `files=8 lines=546` in 78 ms. On git/git, a treeless clone fetched the trees on first view (2.1 s, then 58 ms).
5. [x] File history (`--follow`) and line history (`-L`), opened from the code/diff view's context menu.
   - Done 2026-12-02 (`feat/file-history`):
     - `Git.fileHistory` follows renames, gives each commit the path the file had then, and pages.
     - `Git.lineHistory` runs `-L` from the revision being viewed, up to 200 commits.
     - The commit diff has context menus: Show File History (file header), Show History of These Lines (hunk header) and Show History of This Line. A deleted line is traced from the parent under its old path.
     - The history replaces the graph until Done (Esc). A file's entries show that file's diff with "Show all files", and a line entry shows only the hunks for the tracked lines.
     - The pull request diff has no menu yet: without a local clone that's step 8.
     - Verified with fixture tests (rename followed with paging; `-L` keeps only the commits that touched the line) and light and dark snapshots.
6. [x] Blame gutter:
   - Stream `git blame --porcelain`.
   - Color by an age heatmap: commit-time quantiles mapped to 1–10, like GitHub's `age`.
   - Hover shows the commit and its linked PR (`associatedPullRequests`; confirm the field name by introspection).
   - Done 2026-12-02 (`feat/blame`):
     - "Blame File" sits on a commit diff's file header. A file the commit deleted is blamed from the parent.
     - The file's lines come first (`cat-file blob`, up to 4 MB). Then `blame --incremental -M -C` streams in and fills the gutter about every 100 ms.
     - Ages run from 1 to 10 by where each commit's time ranks among the file's commits.
     - Hovering anywhere in a block's gutter shows the summary, author, date, ID and PR, plus the old path for lines written before a rename. The context menu has Open Pull Request and Copy Commit ID.
     - Introspection confirmed `Commit.associatedPullRequests(first:after:before:last:orderBy:)`. PRs are fetched 100 commits per aliased `object(oid:)` query, which costs 1 point, through the account on the remote's host. `object(oid:)` takes SHA-256 IDs.
     - Deviation from the skill's STTextView: the blame is SwiftUI rows, like the diff. Per-line gutters and hovers are simpler that way, and no new dependency is needed.
     - Verified with:
       - fixture tests (owners after edits and a rename, CRLF, age steps);
       - PR lookup tests (aliases, only object IDs in the document, batches of 100);
       - a live lookup (this repo: `9577561→#17`, `b8e2205→#16`);
       - light and dark snapshots.
     - On `DiffView.swift` (568 lines), blame takes 99 ms with `-C` and 36 ms without.
7. [x] Compare: a branch/ref picker that shows ahead/behind lists and a diff stat (`A...B`).
   - Done 2026-12-02 (`feat/compare`):
     - "Compare…" (⇧⌘C) in the repository header opens base and head pickers: branches, remote branches, and the 100 newest tags.
     - The defaults are the checked-out branch against `origin/HEAD`, or else a local main/master. There's a swap button.
     - The summary reads "X is N ahead of and M behind Y".
     - Tabs: Ahead and Behind (each a commit list beside the commit detail), and Files (the diff from the merge base, with syntax colors).
     - Unrelated histories say there's no merge base.
     - Commit detail and compare share `Git.changes`.
     - Verified with fixture tests (refs newest first with the current one marked; ahead and behind lists and counts; the merge-base diff leaves out the base's own changes; unrelated histories) and light and dark snapshots.
8. [x] No local clone: use GraphQL `Commit.history(path:)` and `Commit.blame(path:)` through `repository.object(expression:)`.
   - Done 2026-12-02 (`feat/remote-history`):
     - Introspection confirmed `Commit.history(after,before,first,last,path,author,since,until)`, `Commit.blame(path:) { ranges { startingLine endingLine age commit } }` and `Blob { text isBinary isTruncated }`.
     - A PR diff's file header offers Show File History and Blame File, which open in a sheet from the PR's head. GitHub has no line-range history, so the line items aren't offered there.
     - The blame query also reads the `<head>:<path>` blob and each commit's PR. It costs 1 point even for 120 ranges.
     - The blame uses GitHub's own ages in the same `BlameLines` rows as a local blame.
     - Verified with decoding and variable tests, a mapping test, and a live test on this repo's README at a fixed commit: history #14 and #2; blame of 5 ranges covering all 51 lines, ages 2 and 8.
9. [x] PR worktree (explicit user action):
   - Run `fetch origin pull/<n>/head`, then `worktree add --detach <dir> FETCH_HEAD`.
   - Offer "Reveal in Finder" and "Open in editor".
   - List and remove worktrees the app created.
   - Done 2026-12-02 (`feat/pr-worktree`):
     - "Check Out…" on an open PR finds a linked clone whose remote, any remote and not just `origin`, points at the PR's repository on the account's host.
     - A sheet shows the exact commands before anything runs. They fetch `pull/<n>/head` (`--no-tags`, no refs created) and add a detached worktree at the fetched commit.
     - Worktrees go under `~/Library/Application Support/AnotherGitUI/Worktrees/<owner>-<name>/pr-<n>`. Checking out again moves the same worktree.
     - Reveal in Finder, and Open in the first editor found (VS Code, Cursor, Zed, Sublime Text, Xcode).
     - A Worktrees menu under the repository header lists the app's worktrees, with Remove… (`worktree remove --force`, behind a confirmation).
     - Verified with:
       - fixture tests (fetch from a local remote, no branch or tag created, a re-checkout that moves the worktree, removal);
       - a plan test (picks the matching remote, the folder, the commands; a missing clone);
       - a live check-out of this repo's `pull/20/head` (64-hex) from GitHub in 1.7 s.
10. [x] "Optimize repository" action when the commit-graph is missing (`commit-graph write --reachable --changed-paths`), behind a confirmation.
    - Done 2026-12-02:
      - A banner appears when a history has more than one page and no commit-graph (`rev-parse --git-path objects/info`).
      - "Optimize…" names the command in its confirmation, runs it, and reloads. A treeless clone gets no `--changed-paths`.
      - Real run: git/git without a graph loaded in 1,988 ms, then logged `no commit-graph; offering Optimize`. Writing the graph (treeless, so without changed paths) took 1.3 s.
11. [x] Open the PR as quangdvn. One PR per feature: #14–#21.

## Done when

- History the size of git/git scrolls smoothly: the first screen shows in ≤ 150 ms and memory stays bounded (paging).
- Blame and history match the `git` CLI output on the fixture repos, and nothing writes to a user repo without an explicit action.
- Checked 2026-12-02:
  - With a commit-graph, git/git's first page of 500 takes 73 ms (median). A cold first open in a Debug build is ~200 ms. Without a graph it takes ~0.8–2 s, which is what the Optimize banner fixes.
  - Memory stays bounded: 500-commit pages, and graph rows folded at 13 columns.
  - Smooth scrolling hadn't been profiled with Instruments here; M4 step 7 measured it: 4–5 ms p95 a frame over 2,000 git/git rows.
  - Every history, blame and compare test runs real git on fixture repositories.
  - The writes (check out, remove worktree, optimize) all run from a button behind a confirmation that names the command.
