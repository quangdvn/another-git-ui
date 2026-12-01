# M2: PR review

Goal: review a PR end to end without the browser: files, diff, threads, a pending review, viewed state, checks and merge.
Branch: `m2-pr-review`. Skills: `github-api`, `swift-app-conventions`, `xcode-build-test`.

## Steps

1. [ ] PR detail query. Check argument and field names by introspection before writing the decoder. It covers:
   - Header: title, state, author, base and head refs, `mergeable`, `isDraft`, `reviewDecision`, `reviewRequests`, `latestReviews`
   - `bodyHTML`
   - `files(first: 100) { nodes { path additions deletions changeType viewerViewedState } }`
   - `reviewThreads(first: 100) { nodes { id isResolved isOutdated path line startLine diffSide comments(first: 50) { nodes { id author { login } bodyHTML createdAt } } } }`
   - `statusCheckRollup { state contexts(first: 100) { … on CheckRun / StatusContext } }`
   → verify: decode a recorded fixture; live smoke test on a public PR
2. [ ] Diff data:
   - Fetch `GET /pulls/{n}/files?per_page=100`, all pages (up to 3,000 files).
   - Parse unified-diff hunks into a model with old and new line numbers and side.
   - Entries without `patch` show a placeholder with "Show with local git" and "Open on GitHub".
   → verify: parser tests for additions, deletions, renames, binary files, no newline at EOF, CRLF and unicode
3. [ ] Diff UI:
   - File tree showing viewed state and line counts.
   - Unified/split toggle.
   - Read-only STTextView diff view with gutters.
   - SwiftTreeSitter highlighting for Swift, TS/JS, Python, Go, JSON, YAML and Markdown; everything else plain.
   → verify: snapshot PNGs; a file of 1,000+ lines scrolls smoothly (check with Instruments)
4. [ ] Threads appear inline at their lines; outdated threads go in a separate list. Support reply, resolve and unresolve.
5. [ ] Pending review:
   - Flow: `addPullRequestReview` (pending) → `addPullRequestReviewThread` (single- or multi-line via `startLine`/`line`, and side) → `submitPullRequestReview` with `COMMENT`, `APPROVE` or `REQUEST_CHANGES`.
   - Suggestions: a fenced `suggestion` block built from the selected range.
   - Discarding the pending review.
   → verify: on a throwaway PR in `quangdvn/another-git-ui`, add comments, reply, resolve and submit `COMMENT`, then check on github.com. Test approval only on someone else's PR (GitHub doesn't allow approving your own)
6. [ ] `markFileAsViewed` and its un-mark counterpart (confirm the un-mark mutation's name by introspection).
7. [ ] Checks tab:
   - Rollup contexts with status and conclusion.
   - Actions job log via `/actions/jobs/{job_id}/logs` (a 302 redirect; drop `Authorization` when following it).
   - A link to re-run on the web.
8. [ ] Merge: `mergePullRequest` with a method picker and a confirm dialog; `enablePullRequestAutoMerge` when checks block the merge.
   → verify: merge or close the throwaway PR, in this repo only
9. [ ] Open the PR as quangdvn; clean up throwaway branches and PRs.

## Done when

- A real PR can be read, commented on and reviewed from the app, and github.com shows the same result.
- PRs with more than 300 files open (via the paginated files list) without errors.
