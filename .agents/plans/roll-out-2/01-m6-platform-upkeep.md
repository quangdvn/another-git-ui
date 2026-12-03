# M6: platform upkeep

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

1. [x] Expiring tokens: `TokenProvider` keeps a token at most 9 minutes, then reads it again.
   - Amended 2026-12-03 after research: gh's JSON reports no expiry, but `gh auth token` refreshes an expiring token once it's within 10 minutes of expiry (`refreshExpiryLeeway`, cli/cli `internal/config/refreshable.go`). So every token gh hands out lives at least 10 more minutes, and 9 minutes is safe for any account, expiring or not. The planned 50 minutes could have held an expired token for 40.
   - The clock is `ContinuousClock`, which keeps counting while the Mac sleeps.
   - Refresh on the first 401, then retry once (already done).
   - Concurrent refreshes share one `gh auth token` call. A 401 on a token that has already been replaced keeps the newer token.
   - The opt-in is `gh auth login --expiring` or `gh config set expiring_credentials enabled` (not `oauth_refresh_tokens`).
   → verify: tests with an injected clock (fresh, aged, concurrent 401s, a stale 401); a real run whose log shows a re-read after 9 minutes while requests keep working. The owner's accounts don't use expiring credentials, and opting in means `gh auth login`, which agents never run, so a check with an opted-in account is left to the owner.
   - Done 2026-12-03 (`fix/expiring-tokens`):
     - `TokenProvider` keeps a token 9 minutes at most, on `ContinuousClock`. After a 401, `GitHubClient` passes the refused token, so a token already replaced stays, and concurrent 401s share one read.
     - `TokenProviderTests`: 9 minutes, a stale 401, and five concurrent 401s sharing one `gh auth token`. `GitHubClientTests` checks the refused token is passed.
     - Real run (installed Release build, 2026-12-03): launch at 14:43:37 read each account's token once ("none kept", 47–192 ms). At 14:52:55 the next request read again, logged `token: read … (aged 555 s) in 225 ms`, and the notifications poll that followed answered 304. The inbox refresh and a PR load after it worked too.
2. [x] `HostFeatures` per account host, read once per launch:
   - stacks, the merge queue and agent merge, from one GraphQL query of `__type(name:)` lookups (`PullRequestStack`, `EnqueuePullRequestInput`, `EnablePullRequestAgentMergeInput`). A missing type comes back `null`;
   - agent tasks, from `GET /agents/tasks?per_page=1`: 200 means yes; 403, 404 or 410 means no;
   - async merge, learned from the first merge: a 404 means no, and the merge falls back (step 3).
   - Event Streams is dropped: nothing in roll-out 2 uses it (see Later).
   - Each feature's own step hides its UI on a host without it (M10, M11, M12).
   → verify: tests with a github.com fake and a GHES fake
   - Done 2026-12-03 (`feat/host-features`):
     - `GitHubClient.hostFeatures()` reads once per client, shares the read between concurrent callers, and doesn't keep a failed read. Its callers come with M10 to M12; reading at launch instead added two requests per account to every launch.
     - `HostFeaturesTests`: github.com (all four), GHES (none, with `/api/v3/agents/tasks`), 403 without the Copilot plan, five callers sharing one read, and a retry after a 502.
     - Live on github.com: all three accounts have every feature, 0.8–1.2 s for a read (1 GraphQL point, plus `/agents/tasks` on its own `mission_control` limit).
3. [x] Merge through `merge-async`.
   - Confirm sends `PUT …/pulls/{n}/merge-async` with:
     - `sha`, the head the user saw;
     - the method;
     - `merge_action: direct_merge`, as today; M11 adds the queue;
     - `bypass_rules`, only when an admin merges a blocked PR (BF-04's gate).
   - Handling the answer:
     - 202: the sheet shows "Merging…" and polls `GET …/merge-async/{uuid}` until it's `merged` or `failed`, then reloads;
     - 200: already merged or queued;
     - 409: polls the UUID of the merge already pending;
     - 400: GitHub's message;
     - 404: falls back to the GraphQL mutation, and remembers that for the host.
   → verify: tests for 202, polling, merged, failed, 409 and the 404 fallback; live on a throwaway PR in this repo
   - Done 2026-12-03 (`fix/merge-async`):
     - `GitHubClient.requestMerge` and `asyncMerge(id:)`. Failures read "GitHub couldn't merge: <reason>" (`GitHubError.mergeFailed`), and two minutes of pending reads `stillMerging`.
     - `AsyncMergeTests` (the body, both possible 409 shapes, the 404 remembered, a 400, polling, an ID that isn't a UUID) and `MergeStoreTests` (waiting, `isMerging` true while waiting, a failure, the GraphQL fallback, bypass only for an admin on a blocked PR, giving up after 50 checks).
     - Live (`MergeLiveTests`, `AGUI_LIVE_MERGE_PR=91`): throwaway PR #91, `test/async-merge-head` into `test/async-merge-base`, merged through the real store in 5.2 s, after 3 checks; GitHub reports it MERGED. The branches were deleted afterwards. The sheet's "Merging…" follows `isMerging`; Computer Use couldn't open the sheet while the owner was using the app, so the label wasn't seen in a window.
4. [x] Test hygiene.
   - GitEngine's `Fixture` deletes its temporary repositories. They had piled up to 1,253 `agui-git-*` folders (189 MB) by 2026-12-02, and 62 more on 2026-12-03.
   - The PR detail asks for the first 100 files only (`files(first: 100)`), so viewed marks past 100 files are missing. Page through the rest.
   → verify: `$TMPDIR` holds no new `agui-git-*` folders after a full `swift test`; a 150-file fixture shows every file's viewed state
   - Done 2026-12-03 (`chore/test-hygiene`):
     - `Fixture` is a final class whose `deinit` removes its `agui-git-<UUID>` folder; the one test that used a temporary `Fixture()` keeps it in a variable. A full `swift test` (268 tests) went from 0 to 0 folders; 116 left by earlier runs were removed.
     - Amended while implementing: eager paging would delay a big PR's detail (each page of 100 files took about 0.6 s, 1 point; about 3 s for 571 files, 15 s for 3,000). So the detail keeps its first 100 files and a cursor (`nextFilesCursor`), and `PullRequestStore` reads the rest with `remainingFiles` once the detail shows. A reload keeps the marks it already had until the new pages arrive.
     - Tests: a 150-file pull request in `PullRequestDetailTests` and in `PullRequestStoreTests`, where marking file 150 as viewed now works (it was refused past the first page).
     - Live: rust-lang/rust#166833 shows marks for all 571 files, 100 with the detail and 471 more in 2.4 s.
5. [x] Live smoke suite (`AGUI_LIVE=1`) covers steps 1 to 3 against github.com: a token read again after a short lifetime, the host features of github.com, and an async merge. It's read-only, except on a throwaway PR in this repo.
   → verify: a green run, logged with counts and costs only
   - Done 2026-12-03 (`test/live-suite`): `aTokenIsReadAgainAfterItsLifetime` counts `gh auth token` runs: with a 1 s lifetime, two requests 1.5 s apart read the token twice, and both work. `hostFeaturesOfGitHubCom` (step 2) and `MergeLiveTests` (step 3, run on #91) were added with their steps. `AGUI_LIVE=1 swift test --filter LiveTests`: 15 tests in 4 suites passed, printing counts, costs and timings (notifications 304 with no quota spent, inbox cost 4, three accounts' host features, the 571-file PR, a job log).
6. [x] From the QA run (F16): a Java grammar, and a quicker first commit detail (4.4 s cold in the run). Measure where the time goes before changing anything.
   - Java comes from `tree-sitter-java` 0.23.5, pinned exact. It's `parser.c` with no external scanner, so the scanner problem that pinned older JavaScript, Python and YAML releases doesn't apply.
   → verify: a Java snapshot with colors; the first detail's time logged before and after
   - Done 2026-12-03 (`feat/java-grammar`):
     - Java highlights from `tree-sitter-java` 0.23.5. All its captures map to the app's token kinds. Tests: a Java sample in `SyntaxHighlighterTests`, and `diff-java-light/dark.png` (keywords, types, methods, strings, comments, numbers).
     - The 4.4 s didn't come back. Measured with a Release build of the package on the QA run's large Java repository (about 8,100 commits, no commit-graph): the first page of 500 commits in 132 ms, each of the newest 8 commits' details in 13–40 ms of git, and highlighting, Java included, in under 8 ms. On this repo the installed app logged its first commit detail in 112 ms, plus 111 ms to load the Swift grammar. Nothing in the commit detail's path was changed. The 4.4 s was likely a cold first `git` after the Mac idled or a Debug build, but neither was recorded, so that stays UNCONFIRMED.
7. [x] Release workflow. Pushing a `v*` tag runs `.github/workflows/release.yml`:
   - it builds the universal app from the tag, as skill `macos-release` does by hand;
   - it zips it with `ditto` and attaches it, with its SHA-256, to a **draft** release.
   - Publishing stays manual, after a real run of that exact zip, downloaded from the draft.
   - Docs-only changes still skip CI (CR-19); tags aren't affected.
   → verify: a throwaway `v0.2.0-rc.1` tag gives a draft release whose zip passes the skill's checks (signature, both architectures, version); then the draft and the tag are deleted
   - Amended while implementing: the workflow refuses a tag that doesn't match the app's version (`v0.3.0` or `v0.3.0-rc.1` for 0.3.0), so the throwaway tag is `v0.2.0-rc.1`, not `v0.2.1-rc.1`. A tag with a `-` makes a prerelease. The draft's notes start with the download steps and the zip's SHA-256, then GitHub's generated list of changes.
   - Done 2026-12-03 (`chore/release-workflow`, #96):
     - Throwaway `v0.2.0-rc.1`: run 47050127544 built, checked, zipped and drafted a prerelease. Its 8.1 MB zip's SHA-256 matched the notes, `codesign --verify --deep --strict` passed with `adhoc,runtime` and no team, and it had both architectures, version 0.2.0 and no sandbox. The draft and the tag were then deleted.
     - Then v0.3.0 came from it: run 47052332885 drafted it, its zip was checked and real-run, and the release was published (skill `macos-release` now follows this flow).
8. [x] Update notice. Once a day, the app reads this repository's latest release (`GET /repos/quangdvn/another-git-ui/releases/latest`).
   - The request is unauthenticated, since the repository is public, and cached with its ETag.
   - When the release is newer than the running app, the app menu and Settings say "Another Git UI X.Y.Z is available", linking to the release page.
   - A switch in Settings turns the check off. Nothing is downloaded or installed.
   → verify: tests with a newer, the same and an older tag, and a 304; a real run against v0.2.0 (no notice) and a faked newer release
   - Done 2026-12-03 (`feat/update-notice`, #97):
     - `ReleaseFeed` (no token, ETag) and `UpdateCheck` (once a day, kept in UserDefaults). The newer release shows in the app menu and in **Settings › Updates**, with the switch. Tests: `ReleaseFeedTests`, `UpdateCheckTests` (version order, daily, ETag, newest, off, relaunch, retry), and `UpdatesSectionTests` (snapshots).
     - Real run (v0.3.0 from the draft): at launch the log said `updates: up to date (latest 0.2.0, running 0.3.0)`, and Settings › Updates said "You have the newest release, 0.3.0." With a newer release (9.9.9) saved in the app's defaults, Settings showed "Another Git UI 9.9.9 is available." and "Open the Release Page"; the entry was then removed. Computer Use can't open the menu bar, so the menu item, which reads the same value, wasn't seen.

## Done when

- A token that expires mid-session and a PR merged through `merge-async` work without errors, and the live suite proves it on github.com.
- A GHES account sees no feature its server lacks. No GHES server is available, so fakes cover it.
- A tag becomes a draft release with the app attached, without a local build.
- The app tells its users when a newer release exists.

## Open questions

- Should a stack merge use GitHub's merge queue when the base branch requires one? M11 builds on this.
