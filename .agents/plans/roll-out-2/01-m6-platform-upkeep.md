# M6: platform upkeep (DRAFT)

Goal: keep the app working as GitHub and gh change underneath it, and make releases routine, before adding features. Each item answers a dated platform change or a gap found in roll-out 1.
Branches: `fix/expiring-tokens`, `feat/host-features`, `fix/merge-async`, `chore/test-hygiene`, `chore/release-workflow`, `feat/update-notice`. Skills: `gh-auth`, `github-api`, `xcode-build-test`, `macos-release`.

## Why now

- **Expiring gh tokens.** gh's expiring, auto-refreshing OAuth tokens became opt-in on 2026-10-21 and "will become the default" ([changelog](https://github.blog/changelog/2026-10-21-github-cli-opt-in-to-expiring-auto-refreshing-oauth-tokens/)). The app re-reads a token after a 401, but otherwise keeps it for the whole session (`TokenProvider`).
- **Stacked PRs land only through the async merge API.**
  - Stacks went GA on 2026-10-06.
  - A stack can only be merged with `PUT /repos/{o}/{r}/pulls/{n}/merge-async`, which returns 202 and an ID to poll ([docs](https://docs.github.com/en/pull-requests/reference/stacked-pull-requests-apis-and-webhooks), [async merge GA 2026-10-01](https://github.blog/changelog/2026-10-01-github-async-merge-api-generally-available/)).
  - The merge sheet uses the synchronous GraphQL `mergePullRequest`.
- **Features differ by host.** Stacks, Event Streams and agent tasks arrive on github.com first; GHES support is "upcoming". Showing a feature the host lacks produces 404s.
- **Releases are public now (CR-14).** v0.2.0 was built and checked by hand. A release per milestone needs a repeatable build. People who downloaded the app need to hear about a new one, since it doesn't update itself.
- **Already done:**
  - BF-03: review requests filed under a higher-priority notification reason;
  - a REST version per host in `GitHubHost`: github.com and GHE.com send 2026-03-10, GHES 2022-11-28;
  - named test defaults suites (#59).

## Steps

1. [ ] Expiring tokens: `TokenProvider` keeps a token only for its lifetime.
   - Read the expiry when gh exposes it; otherwise re-read after 50 minutes.
   - Refresh on the first 401, then retry once (already done).
   - Two refreshes at once share one `gh auth token` call.
   → verify: tests for expiry and concurrent refresh; a live check with an opted-in account (`gh config set oauth_refresh_tokens true`, the setting the changelog names; confirm the key when implementing)
2. [ ] `HostFeatures` per account host: stacks, merge queue, async merge, agent tasks, Event Streams.
   - Each is probed lazily with one cheap request and cached per launch. A 404 or 410 means "not here".
   - Views hide what's missing instead of failing.
   → verify: tests with a github.com fake and a GHES fake; GHES shows no stack UI
3. [ ] Merge through `merge-async`: Confirm enqueues the merge, shows "Merging…", polls the job until it's done, then reloads.
   - Fall back to the GraphQL mutation on hosts without async merge.
   - Keep BF-04's permission gate.
   → verify: tests for 202, poll, done and failed; live on a throwaway PR in this repo
4. [ ] Test hygiene.
   - GitEngine's `Fixture` deletes its temporary repositories. They had piled up to 1,253 `agui-git-*` folders (189 MB) by 2026-12-02, and 62 more on 2026-12-03.
   - The PR detail asks for the first 100 files only (`files(first: 100)`), so viewed marks past 100 files are missing. Page through the rest.
   → verify: `$TMPDIR` holds no new `agui-git-*` folders after a full `swift test`; a 150-file fixture shows every file's viewed state
5. [ ] Live smoke suite (`AGUI_LIVE=1`) covers steps 1 to 3 against github.com. It's read-only, except on a throwaway PR in this repo.
   → verify: a green run, logged with counts and costs only
6. [ ] From the QA run (F16): a Java grammar, and a quicker first commit detail (4.4 s cold in the run). Measure where the time goes before changing anything.
   → verify: a Java snapshot with colors; the first detail's time logged before and after
7. [ ] Release workflow. Pushing a `v*` tag runs `.github/workflows/release.yml`:
   - it builds the universal app from the tag, as skill `macos-release` does by hand;
   - it zips it with `ditto` and attaches it, with its SHA-256, to a **draft** release.
   - Publishing stays manual, after a real run of that exact zip, downloaded from the draft.
   - Docs-only changes still skip CI (CR-19); tags aren't affected.
   → verify: a throwaway `v0.2.1-rc.1` tag gives a draft release whose zip passes the skill's checks (signature, both architectures, version); then the draft and the tag are deleted
8. [ ] Update notice. Once a day, the app reads this repository's latest release (`GET /repos/quangdvn/another-git-ui/releases/latest`).
   - The request is unauthenticated, since the repository is public, and cached with its ETag.
   - When the release is newer than the running app, the app menu and Settings say "Another Git UI X.Y.Z is available", linking to the release page.
   - A switch in Settings turns the check off. Nothing is downloaded or installed.
   → verify: tests with a newer, the same and an older tag, and a 304; a real run against v0.2.0 (no notice) and a faked newer release

## Done when

- A token that expires mid-session, a GHES account, and a PR that needs async merging all work without errors, and the live suite proves it.
- A tag becomes a draft release with the app attached, without a local build.
- The app tells its users when a newer release exists.

## Open questions

- Should a stack merge use GitHub's merge queue when the base branch requires one? M11 builds on this.
- CI-built or locally built releases: overview decision 6.
