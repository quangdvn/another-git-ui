---
name: github-api
description: Use when writing, testing or debugging GitHub API calls in the GitHubAPI module - GraphQL queries and mutations (inbox, PR review, blame/history), REST endpoints (PR files, notifications, Actions logs), ETag caching, rate limits, pagination, SAML SSO and large-diff edge cases.
---

# github-api: client rules and verified facts

## Transport

- Use one `URLSession` per account with the `.ephemeral` configuration, `urlCache = nil` and `requestCachePolicy = .reloadIgnoringLocalCacheData`. We store ETags ourselves, and URLCache would hide 304 responses from our code.
- Base URLs:
  - github.com: `https://api.github.com` and `https://api.github.com/graphql`
  - GHES: `https://<host>/api/v3` and `https://<host>/api/graphql`
  - GHE.com: `https://api.<subdomain>.ghe.com`
- Send these headers on every request: `Authorization: Bearer <token>`, `Accept: application/vnd.github+json`, `X-GitHub-Api-Version` and `User-Agent: AnotherGitUI/<version>`.
  - The version comes from `GitHubHost.apiVersion`: `2026-03-10` for github.com and GHE.com (verified; `2022-11-28` also works), and `2022-11-28` for GHES.
  - GHES docs: a server answers 400 to a version it doesn't include, and with no header it defaults to `2022-11-28`.
- Route by host: `AccountsStore.account(forHost:)` returns the shown account when it's on that host, else the first gh account there. `AppModel.pullRequest(_:)` routes by `summary.url.host()`, so a GHES or GHE.com pull request uses that server's account even while a github.com account is shown.
- GraphQL returns HTTP 200 even when a query fails. Check `errors[]` before reading `data`, and expect partial data alongside errors.

## Rate limits (record them from every response)

- REST:
  - Read the `x-ratelimit-limit|remaining|used|reset|resource` headers. The limit is 5,000 requests per hour per user.
  - On a 403 or 429 with `retry-after`, or when `x-ratelimit-remaining` is 0, back off until the reset time and show it in the UI.
- GraphQL: 5,000 points per hour. Add `rateLimit { cost remaining resetAt }` to every query. Measured: the 4-section inbox count query costs 1 point.
- Secondary limits: at most 900 points per minute for REST and 2,000 for GraphQL. Avoid concurrent bursts and queue writes.
- Conditional requests: send `If-None-Match: <etag>`. A 304 does **not** count against the rate limit (verified on `/notifications`; re-checked 2026-12-01 on both accounts through `GitHubClient`). `If-Modified-Since` returned 200 and **was** counted, so use ETags.
  - `x-ratelimit-remaining` is shared by every client of that user, so it can move between two of our requests. In tests, assert that a 304 didn't *lower* it, not that it stayed equal.
- `/notifications`: never poll faster than `X-Poll-Interval` (60 s observed).
- GraphQL has no ETags, so every query costs points. A large search can fail with GitHub's HTML error page instead of JSON: treat a body that isn't JSON as a transient error.

## GraphQL schema checked against the live API

- `PullRequest` has `reviewThreads`, `reviewDecision`, `statusCheckRollup`, `bodyHTML`, `files`, `mergeable`, `reviewRequests`, `latestReviews`, `timelineItems` and `isInMergeQueue`.
- Mutations: `addPullRequestReview`, `addPullRequestReviewThread`, `addPullRequestReviewThreadReply`, `submitPullRequestReview`, `resolveReviewThread`, `markFileAsViewed`, `requestReviews`, `mergePullRequest`, `enablePullRequestAutoMerge`.
- `Commit` has:
  - `blame(path:)`, which returns `ranges { startingLine endingLine age commit { … } }`; `age` runs from 1 (newest) to 10 (oldest)
  - `history(path:, first:)`
  - `statusCheckRollup`
- Introspection allows at most 2 `__Type.fields` lookups per query (`INTROSPECTION_LIMIT_EXCEEDED`). Check one type per query before writing a decoder.

## Inbox search qualifiers (verified)

- `is:pr is:open review-requested:@me archived:false` includes team requests. `user-review-requested:@me` returns direct requests only.
- `is:pr is:open author:@me archived:false`, `is:open assignee:@me archived:false`, `is:open mentions:@me archived:false`.
- Send **one query per section, concurrently**, rather than one aliased query. GitHub resolves aliased `search` fields one after another: measured 2026-12-01, the 4-search query took 3.5–4.5 s, while one search took 1.3–2 s. Each query costs 1 point.
- Use `issueCount` for badges. Paginate with `pageInfo { endCursor hasNextPage }` (`first` ≤ 100).
- `reviewDecision` and `statusCheckRollup` can be `null`; decode enum values leniently.
- One PR opened by link (`pullRequestSummary`): `repository(owner:name:) { pullRequest(number:) { … } }` with the same `InboxQuery.pullRequestFields`, decoded by `InboxQuery.Node`, 1 point. A missing repository comes back as `"repository": null` with a `NOT_FOUND` error.

## Edge cases

- **Large PRs:** the single-diff endpoint (`Accept: application/vnd.github.diff`) returns 406 above 300 files.
  - Instead, page through `GET /repos/{o}/{r}/pulls/{n}/files?per_page=100` (up to 3,000 files).
  - An entry can lack `patch` (binary or too large). Offer the local git diff or "Open on GitHub".
  - GraphQL `files(first: 100)` pages take about 0.6 s and 1 point each: show the detail with the first page, then read the rest.
- **SAML SSO orgs:**
  - A 403 with `X-GitHub-SSO: required; url=<url>` means: show an "Authorize" banner with that URL (it expires after 1 h).
  - `X-GitHub-SSO: partial-results; organizations=<ids>` means the results silently leave out those orgs. Show "results incomplete".
- **GitHub hosts SHA-256 repos.** This repo advertises `object-format=sha256`, while `cli/cli` advertises `sha1`. Treat `sha` and `oid` as opaque hex strings of 40 or 64 characters.
- **A 404 often means no access** (private repo or missing scope). Compare `X-OAuth-Scopes` with `X-Accepted-OAuth-Scopes`.
- **Actions job logs:** `GET /repos/{o}/{r}/actions/jobs/{job_id}/logs` redirects (302) to a short-lived URL. Drop the `Authorization` header when following that redirect.
  - The first hop goes through `send(…, followRedirects: false)`. Its task delegate refuses the redirect, so the token never reaches the blob host.
  - Only check runs whose `checkSuite.app.slug` is `github-actions` are jobs. A running job's log blob doesn't exist until it finishes (404 `BlobNotFound`), so follow its steps (`GET …/actions/jobs/{id}`) instead (BF-19).
  - Step times are whole seconds, so a step's last lines, often its `##[error]`, share a second with the next step's start. A step's first line is `##[group]Run …`, `Post job cleanup.` or `Cleaning up orphan processes` (all 22 such boundaries in a macOS and a Linux job, 2026-12-03). Skipped steps get a start but print nothing.
  - A run's jobs page at 100 (vercel/next.js ran 109), and an unchanged page answers 304. `needs:` isn't in the API: read the workflow file at the run's `head_sha` (CR-20).
  - A log starts with a BOM, and each line is `2026-12-03T05:48:13.8297320Z <text>`. `##[group]`, `##[endgroup]`, `##[error]`, `##[warning]` and `##[notice]` mark groups and annotations (`JobLog.swift`).
- **Commit → pull request** (introspected 2026-12-02):
  - Use `Commit.associatedPullRequests(first:after:before:last:orderBy:)`. The first node is usually the PR that merged the commit.
  - Batch the lookups as aliases: `c0: object(oid: "<id>") { ... on Commit { associatedPullRequests(first: 1) { nodes { number title url state } } } }`. 16, or 100, aliases cost 1 point.
  - `object(oid:)` takes 64-hex SHA-256 IDs.
  - Commits GitHub doesn't have come back null.
  - Put only validated lowercase hex IDs into the document.
- **A branch's pull request** (CR-13): one query reads `ref(qualifiedName:)`, `pullRequests(headRefName:…)` (leave out `isCrossRepository` ones) and `defaultBranchRef`; 44 aliases cost 1 point.
- **References in commit messages** (M7, checked live 2026-12-03):
  - Batch `r12: issueOrPullRequest(number: 12) { __typename ... on Issue { number title url state } ... on PullRequest { number title url state isDraft } }` per repository; 100 aliases cost 1 point. A number nothing has comes back null beside a `NOT_FOUND` error, with the others intact. GraphQL's `Int` is 32-bit, so a larger number fails the whole query: leave it out.
  - `GET /repos/{o}/{r}/autolinks` answers an admin (`key_prefix`, `url_template`, `is_alphanumeric`, the last missing on older Enterprise servers) and 404 to anyone else.
- **History and blame without a clone** (introspected 2026-12-02):
  - Go through `repository.object(expression: <commit>)`, using `... on Commit { history(path:first:) }` or `... on Commit { blame(path:) { ranges { startingLine endingLine age commit } } }`. `age` is already 1–10.
  - Read the text with a second alias, `file: object(expression: "<commit>:<path>") { ... on Blob { text isBinary isTruncated } }`.
  - A blame with each range's `associatedPullRequests(first: 1)` and the blob costs 1 point (120 ranges measured).
  - There's no line-range history (`-L`) in the API.
- **Merging:**
  - `mergePullRequest` takes `expectedHeadOid`, so a push made after the user confirms fails the merge instead of merging unseen commits.
  - Offer only the methods the repository allows (`mergeCommitAllowed`, `squashMergeAllowed`, `rebaseMergeAllowed`), and pre-select `viewerDefaultMergeMethod`.
  - Auto-merge requires the repo setting (`autoMergeAllowed`, off in this repo) and a merge that is actually blocked (`mergeStateStatus` other than `CLEAN`).
  - `PUT /repos/{o}/{r}/pulls/{n}/merge-async` (M6, `AsyncMerge.swift`) is GitHub's recommended merge since 2026-10-01 and the only one that lands stacks. Body: `sha` (the head the user saw), `merge_method`, `merge_action: direct_merge`, `bypass_rules` (an admin merging a BLOCKED PR). It answers `status` pending, merged, enqueued or failed. Poll a pending one at `GET …/merge-async/{uuid}` (kept 24 h; the app checks every 1 s for 10 s, then every 3 s, 50 checks). A 409 means one is already pending, and carries its UUID. A 404 means the server has none (GHES): merge with GraphQL `mergePullRequest`, and stop asking on that client.
- **Applying review suggestions** (M9, verified live 2026-12-04). No API applies one, so write the files:
  - `createCommitOnBranch(input: {branch: {repositoryNameWithOwner, branchName}, message: {headline}, fileChanges: {additions: [{path, contents: <base64>}]}, expectedHeadOid})` returns `commit { oid }`. A branch that moved fails with a GraphQL error of `type: "STALE_DATA"` ("Expected branch to point to …").
  - It writes plain files only (mode `100644`), so an executable or a link would change. Read each file as `object(expression: <head>) { ... on Commit { f0: file(path: $p0) { mode object { ... on Blob { oid text } } } } }`: `mode` is 33188, 33261 (executable) or 40960 (link). A missing path comes back null beside a `NOT_FOUND` error.
  - `Blob.text` is GitHub's conversion to UTF-8: a Latin-1 file comes back converted, with `isBinary: false`. Write a text back only when git's hash of its UTF-8 bytes (`blob <n>\0…`, SHA-1 or SHA-256 by the ID's length) equals `oid`.
  - Offer suggestions only where `PullRequest.viewerCanApplySuggestion` is true, and skip comments with `isMinimized` (hidden as spam, off-topic, outdated…). A REST single-line review comment gets `startLine == line`, with `startDiffSide` null.
- **You cannot approve your own PR.** Test the approve flow on someone else's PR; on your own, use the `COMMENT` event. GitHub's error text is "Review Can not approve your own pull request".
- **Up Next and review at scale** (checked 2026-12-04):
  - Single fields, no connection: `PullRequest.viewerLatestReview { state submittedAt commit { oid } }`, `viewerLatestReviewRequest`, `isReadByViewer`, `viewerCanApplySuggestion`. The inbox search with these, `mergeStateStatus`, `repository { viewerPermission }` and the last 5 `REVIEW_REQUESTED_EVENT`s still costs 1 point a section.
  - `MergeStateStatus`: CLEAN, HAS_HOOKS, UNSTABLE (non-passing checks), BLOCKED, BEHIND, DIRTY (conflicts), UNKNOWN (not worked out yet).
  - A file's `viewerViewedState` VIEWED turns DISMISSED when a push changes that file; unchanged files stay VIEWED.
  - `reviewDecision` is null wherever the base branch requires no reviews, approved or not.
    - To know what reviewers said, read `reviews(states: [APPROVED, CHANGES_REQUESTED], last: 20) { nodes { state author { login } } }` and take each reviewer's latest. A dismissed review is DISMISSED, so it drops out. The inbox section query still costs 1 point with it.
    - `latestReviews` is each reviewer's literal latest: an approval followed by a comment reads COMMENTED.
    - `latestOpinionatedReviews` left out a repository owner's approval.
  - Every app author is `__typename` `Bot` with its slug as `login`, such as `copilot-swe-agent`, `claude` or `dependabot`, never `…[bot]`.
  - Copilot's review marks are on `PullRequestReviewComment`: `isCopilotCodeReview` and `copilotCodeReviewSeverity` (LOW, MEDIUM, HIGH). No mutation applies a PR suggestion (only issue suggestions), so commit with `createCommitOnBranch`.
  - REST `compare` takes `base...head` only; `base..head` is a 404. Its files stop at 300. With `per_page=1` it still lists them, with one commit instead of up to 250. `GET …/commits/{sha}` pages its files 300 at a time.
  - A merge of the base into a PR's branch (GitHub's Update branch) puts the base's changes in `reviewed...head`. `GET …/pulls/{n}/commits` gives each commit's `parents`, which shows the merges.
    - It lists commits by date, not ancestry: a side commit merged in later can come before the reviewed one. Walk the parents instead.
    - It lists only the **newest** 250, and so does GraphQL `PullRequest.commits`, though `totalCount` counts them all. nodejs/node#65461 has 388 commits, and both gave positions 138–387 of `compare`'s pages (2026-12-04).
  - The 50 most recently updated open PRs with `files(first: 100) { nodes { path } }` cost 1 point, 1.3–2.1 s on repositories with about 3,000 open PRs.
  - A fork PR's head commit can be read through the base repository: `object(expression: "<headRefOid>:.gitattributes") { ... on Blob { text } }` (kubernetes/kubernetes, 1 point, 2026-12-04).
  - `Blob.text` is cut at 512,000 bytes, with `isTruncated: true`; kubernetes's 4.38 MB swagger.json came back exactly that long (2026-12-04). Ask for `isTruncated` before trusting a file's text.
- **Reviews, verified 2026-12-01 on a throwaway PR:**
  - `latestReviews` leaves out the PR author's own reviews.
  - REST single comments and replies each create a `COMMENTED` review with an empty body.
  - For a few seconds after `deletePullRequestReview`, `reviewThreads.totalCount` still counts the discarded thread.
  - A failed mutation returns `{"data":{"field":null},"errors":[…]}`, so check `errors` even when `data` is present.

## Testing

- Put URLSession behind `HTTPTransport` and test with recorded fixtures (headers and body). Scrub tokens and use fake logins.
- Live smoke tests are read-only by default. Mutation smoke tests run only on repos owned by `quangdvn`: open a throwaway draft PR from a branch in a `$TMPDIR` worktree, and afterwards close it with `--delete-branch`, remove the worktree and `git fetch --prune`. The test variables are in skill `xcode-build-test`.
