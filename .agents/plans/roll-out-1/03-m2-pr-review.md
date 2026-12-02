# M2: PR review

Goal: review a PR end to end without the browser: files, diff, threads, a pending review, viewed state, checks and merge.
Branches (one PR per feature): `feat/pr-detail` (step 1, plus read-only previews for steps 4 and 7), then `feat/diff` (steps 2–3), `feat/review` (steps 4–6), `feat/checks-merge` (steps 7–8). Skills: `github-api`, `swift-app-conventions`, `xcode-build-test`.

## Steps

1. [x] PR detail query. Check argument and field names by introspection before writing the decoder. It covers:
   - Header: title, state, author, base and head refs, `mergeable`, `isDraft`, `reviewDecision`, `reviewRequests`, `latestReviews`
   - `bodyHTML`
   - `files(first: 100) { nodes { path additions deletions changeType viewerViewedState } }`
   - `reviewThreads(first: 100) { nodes { id isResolved isOutdated path line startLine diffSide comments(first: 50) { nodes { id author { login } bodyHTML createdAt } } } }`
   - `statusCheckRollup { state contexts(first: 100) { … on CheckRun / StatusContext } }`
   → verify: decode a recorded fixture; live smoke test on a public PR
   - Done 2026-12-01:
     - The query costs 1 point. `cli/cli#15178` loads in 1.4 s (4 files, 2 threads, 25 checks).
     - The native detail pane sits beside the inbox list: header, reviewers, `bodyHTML` in a JS-disabled `WebView`, files with viewed state, thread previews, and checks.
2. [x] Diff data:
   - Fetch `GET /pulls/{n}/files?per_page=100`, all pages (up to 3,000 files).
   - Parse unified-diff hunks into a model with old and new line numbers and side.
   - Entries without `patch` show a placeholder with "Show with local git" and "Open on GitHub".
   → verify: parser tests for additions, deletions, renames, binary files, no newline at EOF, CRLF and unicode
3. [x] Diff UI:
   - File tree showing viewed state and line counts.
   - Unified/split toggle.
   - Read-only STTextView diff view with gutters.
   - SwiftTreeSitter highlighting for Swift, TS/JS, Python, Go, JSON, YAML and Markdown; everything else plain.
   → verify: snapshot PNGs; a file of 1,000+ lines scrolls smoothly (check with Instruments)
   - Done 2026-12-01 (`feat/diff`), with two deviations:
     - The diff is **SwiftUI rows** (one flattened `LazyVStack`), not STTextView, so that step 4 can put threads between lines. Files over 400 lines start collapsed.
     - Syntax highlighting with SwiftTreeSitter is a separate follow-up PR (`feat/syntax-highlighting`).
   - Verified so far: parser tests (CRLF, unicode, no newline at EOF, git preamble, split pairing), unified and split snapshots in light and dark, and live paging of `cli/cli#15178` (4 files, 440 lines, 2 per page).
   - Not done yet: the Instruments scroll check on a 1,000+ line file.
   - Syntax highlighting done 2026-12-02 (`feat/syntax-highlighting`):
     - A new `Highlight` module uses swift-tree-sitter 0.10.0 with nine grammars: Swift, TypeScript, TSX, JavaScript, Python, Go, JSON, YAML and Markdown (the block grammar).
     - All versions are pinned exactly. JavaScript, Python and YAML are pinned to the last releases whose manifests list `scanner.c` (see skill `xcode-build-test`).
     - Each file is parsed per side off the main actor, and colors arrive progressively.
     - Verified with one test per language plus a diff-side mapping test (in `swift test` and in Xcode), and with light and dark snapshots.
     - The app bundle carries all ten query bundles.
4. [x] Threads appear inline at their lines; outdated threads go in a separate list. Support reply, resolve and unresolve.
5. [x] Pending review:
   - Flow: `addPullRequestReview` (pending) → `addPullRequestReviewThread` (single- or multi-line via `startLine`/`line`, and side) → `submitPullRequestReview` with `COMMENT`, `APPROVE` or `REQUEST_CHANGES`.
   - Suggestions: a fenced `suggestion` block built from the selected range.
   - Discarding the pending review.
   → verify: on a throwaway PR in `quangdvn/another-git-ui`, add comments, reply, resolve and submit `COMMENT`, then check on github.com. Test approval only on someone else's PR (GitHub doesn't allow approving your own)
   - Done 2026-12-01 (`feat/pending-review`), on throwaway PR #8:
     - The live run covered start review, a line comment with a suggestion (pending, 1 comment), submit `COMMENT` (the thread count went up), start and discard a second review, and a self-approval (refused: "Can not approve your own pull request").
     - PR #8 has been closed and its branch deleted.
     - The UI comments on single lines (a "+" in each line's gutter). The API already supports ranges (`startLine`); a range-selection UI comes later.
     - Approve and Request changes are disabled on your own PR (`viewerDidAuthor`).
6. [x] `markFileAsViewed` and its un-mark counterpart (confirm the un-mark mutation's name by introspection).
   - Done 2026-12-01 (`feat/review-threads`):
     - Introspection confirmed `unmarkFileAsViewed`.
     - Threads sit inline under their line (`LEFT` threads by old line, `RIGHT` by new). Outdated threads go at the end of their file.
     - Reply, Resolve/Unresolve and the per-file "Viewed" checkbox work; the checkbox updates optimistically and reverts on failure.
     - The live round trip on throwaway PR #8 confirmed reply (1→2 comments), resolve→unresolve, and viewed→unviewed on GitHub.
7. [x] Checks tab:
   - Rollup contexts with status and conclusion.
   - Actions job log via `/actions/jobs/{job_id}/logs` (a 302 redirect; drop `Authorization` when following it).
   - A link to re-run on the web.
   - Done 2026-12-02 (`feat/checks-merge`):
     - The first hop does not follow redirects. The signed `Location` is then fetched without `Authorization` (unit-tested with a fake transport).
     - A live fetch of a `cli/cli#15178` CodeQL job log returned 1,746 lines (170 KB). The sheet shows the last 3,000 lines.
     - Each check has "Details" (its page on GitHub, where Re-run is), and Actions jobs also have "Log".
8. [x] Merge: `mergePullRequest` with a method picker and a confirm dialog; `enablePullRequestAutoMerge` when checks block the merge.
   → verify: merge or close the throwaway PR, in this repo only
   - Done 2026-12-02:
     - The sheet offers only the methods the repository allows, defaults to `viewerDefaultMergeMethod`, explains `mergeStateStatus`, and passes `expectedHeadOid` so a newer push can't slip in.
     - Live: throwaway PR #11 (`smoke/merge-head` → `smoke/merge-base`, SQUASH) reached `state=merged`. `main` was not touched, and both branches were deleted.
     - Enable/disable auto-merge is unit-tested only. This repo has auto-merge turned off (`autoMergeAllowed: false`, so the sheet hides it) and `main` is unprotected, so nothing ever blocks a merge here.
9. [x] Open the PR as quangdvn; clean up throwaway branches and PRs.
   - PRs #6, #7, #9, #10 and #12 were merged as quangdvn. Throwaway PRs #8 (closed) and #11 (merged into a throwaway base) left no `smoke/*` branches behind.

## Done when

- A real PR can be read, commented on and reviewed from the app, and github.com shows the same result.
- PRs with more than 300 files open (via the paginated files list) without errors.
- Verified 2026-12-02:
  - Reading, commenting and reviewing were checked live on throwaway PR #8 (steps 4–6).
  - `rust-lang/rust#166833` (571 files) loads its detail and all 6 pages of files (571 of 571, 570 with patches) in about 6 s: `GitHubAPILiveTests.pullRequestWithMoreThan300FilesOpens`.
  - Open follow-ups:
    - The detail query reads viewed state for the first 100 files only, so files after that show no "Viewed" toggle.
    - The Instruments scroll check.
    - A UI for selecting multi-line comment ranges.
