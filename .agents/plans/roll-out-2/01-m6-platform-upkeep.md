# M6: platform upkeep (DRAFT)

Goal: keep v0.1 working as GitHub and gh change underneath it, before adding features. Each item answers a dated platform change.
Branches: `fix/expiring-tokens`, `feat/host-features`, `fix/merge-async`, `chore/test-hygiene`. Skills: `gh-auth`, `github-api`, `xcode-build-test`.

## Why now

- **Expiring gh tokens.** gh's expiring, auto-refreshing OAuth tokens became opt-in on 2026-10-21 and "will become the default" ([changelog](https://github.blog/changelog/2026-10-21-github-cli-opt-in-to-expiring-auto-refreshing-oauth-tokens/)). v0.1 already re-reads a token after a 401, but it keeps a token for the whole session.
- **Stacked PRs land only through the async merge API.** Stacks went GA on 2026-10-06, and a stack can only be merged with `PUT /repos/{o}/{r}/pulls/{n}/merge-async`, which returns 202 and an ID to poll ([docs](https://docs.github.com/en/pull-requests/reference/stacked-pull-requests-apis-and-webhooks), [async merge GA 2026-10-01](https://github.blog/changelog/2026-10-01-github-async-merge-api-generally-available/)). v0.1's merge sheet uses the synchronous GraphQL `mergePullRequest`.
- **Features differ by host.** Stacks, Event Streams and agent tasks arrive on github.com first; GHES support is "upcoming". Showing a feature the host lacks produces 404s.
- **REST version.** The 2026-03-10 REST version is breaking (it drops `merge_commit_sha`, which we don't read). Versions are kept at least 24 months ([breaking changes](https://docs.github.com/en/rest/about-the-rest-api/breaking-changes?apiVersion=2026-03-10)). Pin the version per host and test each bump.
- **Already done:** BF-03 (review requests filed under a higher-priority notification reason, 2026-12-01).

## Steps

1. [ ] Expiring tokens: `TokenProvider` keeps a token only for its lifetime.
   - Read the expiry when gh exposes it; otherwise re-read after 50 minutes.
   - Refresh on the first 401, then retry once (already done).
   - Two refreshes at once share one `gh auth token` call.
   → verify: tests for expiry and concurrent refresh; live check with an opted-in account (`gh config set oauth_refresh_tokens true`, the setting the changelog names; confirm the key when implementing)
2. [ ] `HostFeatures` per account host: stacks, merge queue, Event Streams, agent tasks, REST version.
   - Probed lazily: one cheap request each, cached per launch. A 404 or 410 means "not here".
   - Views hide what's missing instead of failing.
   → verify: tests with a github.com fake and a GHES fake; GHES shows no stack UI
3. [ ] Merge through `merge-async`: Confirm enqueues the merge, shows "Merging…", polls the job until done, then reloads.
   - Fall back to the GraphQL mutation on hosts without async merge.
   - Keep BF-04's permission gate.
   → verify: tests for 202, poll, done and failed; live on a throwaway PR in this repo
4. [ ] Test hygiene (open follow-ups from roll-out 1):
   - GitEngine's `Fixture` deletes its temp repositories.
   - Tests stop leaking UserDefaults suites (done in roll-out 1, #59).
   - The viewed state is right past 100 files.
   → verify: `$TMPDIR` holds no new `agui-git-*` folders and `~/Library/Preferences` no new test plists after a full `swift test`
5. [ ] Live smoke suite (`AGUI_LIVE=1`) covers the above against github.com, with each account read-only.
   → verify: green run, logged with counts and costs only
6. [ ] From the QA run (F16): a Java grammar, and a quicker first commit detail (4.4 s cold in the run). Measure where the time goes before changing anything.
   → verify: a Java snapshot with colors; the first detail's time logged before and after

## Done when

A token that expires mid-session, a GHES account, and a PR that needs async merging all work without errors, and the live suite proves it.

## Open questions

- Should a stack merge use GitHub's merge queue when the base branch requires one? M9 builds on this.
