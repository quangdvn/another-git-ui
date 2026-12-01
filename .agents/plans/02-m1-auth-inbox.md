# M1: accounts, review inbox, notifications

Goal: open the app and, within ~1 s, see what needs attention for each account. Add a menu-bar count and notifications for new review requests.
Branches (one PR each, per the owner's "branch and PR for each feature"): `feat/github-client` (steps 1–2), `feat/inbox` (steps 3–7), `feat/notifications` (step 8). Skills: `gh-auth`, `github-api`, `swift-app-conventions`.

## Steps

1. [x] `GHAuth.TokenProvider` actor:
   - `token(for: AccountID)` and `invalidate(_:)`
   - Child-process environment as described in the skill
   - Config-dir watcher exposed as a debounced `AsyncStream<Void>`
   → verify: fixture tests pass. The opt-in live test gets a token for both accounts and prints only the prefix and length
2. [x] `GitHubAPI` core:
   - `HTTPTransport` plus a URLSession implementation configured per the skill
   - `GitHubClient.rest(_:)` with an ETag store (a 304 returns the cached body) and `graphQL(_:variables:)` with `errors[]` handling
   - `RateLimitState`
   - Typed errors: `unauthorized`, `ssoRequired(url)`, `rateLimited(resetAt)`, `http(status, message)`, `graphQL([GraphQLError])`, `decoding`. Partial SSO results aren't an error (the data still arrives): responses carry `ssoPartialOrganizations`, and GraphQL responses also carry `errors` next to `data`
   - On 401: `TokenProvider.invalidate`, then one retry
   → verify: fixture tests for 200, 304, 401, 403 with SSO, 429, and GraphQL errors
3. [ ] Inbox query: one GraphQL document with aliased sections `reviewRequested`, `authored`, `assigned` and `mentioned` (qualifiers in skill `github-api`), `first: 50` each.
   - Per PR: `id number title url isDraft updatedAt repository { nameWithOwner } author { login avatarUrl } reviewDecision statusCheckRollup { state } additions deletions comments { totalCount }`
   - Plus `issueCount` per section and `rateLimit { cost remaining resetAt }`
   → verify: a live smoke test prints each section's count and the cost (expect single-digit points); decode test against a recorded fixture
4. [ ] Cache: per-account JSON snapshots (`inbox.json`, `etags.json`) in Application Support, written atomically, never containing tokens.
   → verify: round-trip unit test; log timestamps show the snapshot rendered before any network call
5. [ ] `AppState` stores:
   - `AccountsStore`: accounts come from GHAuth; the selected account persists in UserDefaults; the list refreshes on config changes.
   - `InboxStore`: snapshot first, then refresh; state per section; errors become banners (SSO authorize, partial results, rate limited, sign in again).
   → verify: store tests with fakes covering snapshot-then-refresh, the 401 path and the SSO banner
6. [ ] UI:
   - Sidebar sections with counts.
   - PR rows: repo, number, title, author avatar, CI dot, review decision, relative update time, draft badge.
   - Toolbar account picker, ⌘R to refresh, open PR in the browser (the native view comes in M2), empty and error states.
   → verify: snapshot PNGs (populated, empty, error) and a real run
7. [ ] `MenuBarExtra`: review-requested count, the top 5 PRs, and "Open Another Git UI".
   → verify: in a real run, the count equals `reviewRequested.issueCount`
8. [ ] Notifications: a `NotificationsPoller` actor.
   - Polls `GET /notifications` with an ETag, every `max(60 s, X-Poll-Interval)`.
   - New threads with `reason == "review_requested"` post a local notification through `UNUserNotificationCenter`. Ask for permission when the user enables this in Settings.
   - Clicking the notification opens the PR.
   → verify: logs show steady-state 304s with an unchanged `x-ratelimit-remaining`; a fixture test covers new-thread detection
9. [ ] Open the PR as quangdvn.

## Done when

- The cached inbox is visible at launch (under 200 ms after the window appears), a refresh takes about 1 s, and the counts match GitHub on the web.
- Polling only spends rate limit when something changed (304s in the logs prove it).
- Switching accounts never calls `gh auth switch`, and logging in or out in a terminal updates the app without a restart.
