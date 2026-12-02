# another-git-ui: overview (source of truth)

Planned 2026-12-01 by github_copilot from web research plus live checks on this Mac. Run the milestones in order; each has its own plan file. Change requests (`cr-*.md`) amend the plans; see "Change requests" below.

## Product

- **What:** a lightweight native macOS app that reuses the `gh` login (no separate sign-in) to show GitHub work and local git history. Think GitLens outside the editor: review-first and keyboard-driven.
- **v1 user:** the owner, who has several gh accounts on github.com.
- **Edge over GitLens:** its Commit Graph, Launchpad (PR inbox), Visual History and Worktrees are paid GitLens Pro features on private repos. Here they are native and free.
- **Non-goals for v1:** staging, committing and rebasing; Windows and Linux; the Mac App Store; published binaries (the owner builds locally, others build from source).

## Decisions

| Topic | Decision | Why / evidence |
|---|---|---|
| Language / UI | Swift 6 (6.4.2), SwiftUI plus AppKit where needed, Xcode 27.2 | Smallest native footprint and built-in macOS integrations. The app mostly waits on the network, not the CPU |
| Minimum OS | macOS 26.0 | SwiftUI `WebView`; 100k-item lists load 6× and update 16× faster (WWDC25) |
| Distribution | Local builds only (ad-hoc signed, "Sign to Run Locally"), open source so others build from source. App Sandbox OFF, Hardened Runtime ON. No Developer ID or notarization for now | Owner decision 2026-12-01. The sandbox stays off because child processes of a sandboxed app inherit its sandbox, so gh could not read its config or Keychain item |
| Design | Claude-style content layer on Apple Liquid Glass chrome | CR-01 (`../change-request/cr-01-claude-liquid-glass-design.md`), owner request 2026-12-01 |
| Auth | gh only for `auth status --json hosts` and `auth token -h -u`; tokens kept in memory | `gh auth token` is the supported interface. Reading gh's Keychain item directly triggers password prompts |
| API | Own URLSession client (GraphQL + REST) | Measured median of 5 runs: `gh api` 533 ms vs. warm URLSession 335 ms |
| Local git | System `git` CLI behind a `GitEngine` protocol | First 500 commits of git/git (86k) in 114 ms. Could swap in gitoxide via UniFFI later |
| Project files | XcodeGen `project.yml` + a local SwiftPM package for the logic | Text-only project files suit agents; package modules test headlessly with `swift test` |
| Processes | swift-subprocess 1.0.x | Async streaming of stdout/stderr, cancellation; 1.0 shipped 2026-08 |
| Cache | Codable JSON snapshots first; SQLite (GRDB) only once queries are needed | Lightweight; launch shows the snapshot instantly |
| Code view | STTextView + SwiftTreeSitter with a few grammars | Maintained TextKit 2 view; CodeEditSourceEditor calls itself not production-ready |
| AI (M4) | Apple Foundation Models, on-device by default | Private: no code leaves the Mac unless the user opts in |
| Updates | None: users pull and rebuild. Sparkle and a Homebrew cask are parked until the owner decides to publish binaries | Owner decision 2026-12-01 |
| Rejected | Tauri 2 (web UI, 20–100 MB idle RAM); GPUI (no official crates.io release, unstable API); Rust core in v1 | Revisit only for cross-platform needs or a heavy git engine |

## Verified facts (2026-12-01, macOS 27.2.1, gh 2.106.0, Git 2.54)

- **gh discovery:** an app launched from Finder has no Homebrew on PATH. `zsh -lc 'command -v gh'` finds `/opt/homebrew/bin/gh` in 206 ms.
- **gh accounts and tokens:**
  - `gh auth status --json hosts` lists every account (host, login, active, state, tokenSource, scopes, gitProtocol) and never includes tokens.
  - `gh auth token -u <login>` takes 166–234 ms and also works for inactive accounts.
- **Inbox cost:** the GraphQL inbox count query (4 searches) costs 1 point of the 5,000/h budget, ~0.9 s on a cold connection. `review-requested`, `user-review-requested` and `mentions` qualifiers all work.
- **`/notifications` polling:**
  - `If-None-Match` returns 304 without reducing the rate limit.
  - `If-Modified-Since` returned 200 and was counted.
  - `X-Poll-Interval` is 60.
- **Live GraphQL schema:** has every PR-review mutation, `PullRequest.reviewThreads/statusCheckRollup/bodyHTML/files` and `Commit.blame/history`. Introspection allows at most 2 `__Type.fields` per query.
- **REST:** accepts `X-GitHub-Api-Version: 2026-03-10`. The single-diff endpoint returns 406 above 300 files.
- **git/git full log** (`--all --topo-order`): 2.26 s, or 0.87 s with a commit-graph.
- **Correction to the earlier research note:** `safe.bareRepository=explicit` in agent shells comes from injected `GIT_CONFIG_*` env vars. It is not a Git default and not the user's config.
- **Xcode:** 27.2 (27B52) installed, first launch and license done. The owner ran `xcode-select -s /Applications/Xcode.app/Contents/Developer` and installed XcodeGen 2.49.0 (both checked 2026-12-01).
- **SHA-256 repo:**
  - The GitHub repo advertises `object-format=sha256` (`cli/cli` advertises `sha1`), so the local repo was initialized with `--object-format=sha256`.
  - Pushing from a SHA-1 local repo fails with "the receiving end does not support this repository's hash algorithm".
  - REST `sha` and GraphQL `oid` are 64 characters; `abbreviatedOid` is 7.
  - UNCONFIRMED: some libgit2-based GUIs may not open SHA-256 repos (the git CLI works).

## Architecture

```
App (thin)  scenes: main window (NavigationSplitView), MenuBarExtra badge, ⌘K palette, Settings
AppUI       views + AppKit bridges (STTextView diff/code views)
AppState    @Observable stores: Accounts, Inbox, PullRequest, Checks, Notifications, History
GHAuth      GhLocator → `gh auth status --json hosts` → `gh auth token -h -u`; config-dir watcher
GitHubAPI   URLSession (no URLCache), GraphQL/REST, ETag store, rate limits, SSO, 406 fallback
GitEngine   `git -C … -z`, streamed through Shell (swift-subprocess)
Cache       JSON snapshots in ~/Library/Application Support/AnotherGitUI/<host>/<login>/ (GRDB later)
```

## Features and data sources

| Feature | Source | Milestone |
|---|---|---|
| Review inbox (review requested, mine, assigned, mentions) with CI and review state | One GraphQL `search` per section, sent concurrently (aliased searches run one after another) | M1 |
| Notifications and menu-bar badge | REST `/notifications` + ETag + `X-Poll-Interval` | M1 |
| PR review: files, diff, threads, suggestions, viewed state, submit | REST `/pulls/{n}/files` + GraphQL review mutations | M2 |
| Checks and logs | `statusCheckRollup` + `/actions/jobs/{id}/logs` | M2 |
| Commit graph, file/line history, blame heatmap, compare | git CLI | M3 |
| Remote blame and history without a clone | GraphQL `Commit.blame/history` | M3 |
| ⌘K palette, global hotkey, App Intents/Spotlight, deep links, AI summaries, GHES | — | M4 |
| README build-from-source, contributing notes, CI | — | M5 |

## Milestones

- [x] M0: project setup → `01-m0-project-setup.md` (PR #2)
- [x] M1: accounts, inbox, notifications → `02-m1-auth-inbox.md` (PRs #3, #4, #5; refresh ~2 s is bound by GitHub search latency)
- [x] M2: PR review → `03-m2-pr-review.md` (PRs #6, #7, #9, #10, #12, #13 syntax highlighting; follow-ups: viewed state past 100 files, the Instruments scroll check, multi-line comment selection)
- [x] M3: GitLens-style history → `04-m3-history.md` (PRs #14–#21; scrolling measured in M4 step 7)
- [x] M4: power features → `05-m4-power-features.md` (PRs #22–#28; App Intents run only in a team-signed build; summaries on device only)
- [x] M5: OSS readiness → `06-m5-oss-readiness.md` (replaced the release milestone on 2026-12-01; PR #29, CI, `v0.1.0`)

## Change requests

- [x] CR-01: Claude-style content on Apple Liquid Glass → `../change-request/cr-01-claude-liquid-glass-design.md` (accepted 2026-12-01; applies from M0)

## Risks

- **gh flags or output change:** pin the behaviour with fixtures, and show "update gh" when `--json` or `-u` is unsupported.
- **SSO orgs silently missing from search:** handle `X-GitHub-SSO` in M1.
- **Huge repos or diffs:** paging, streaming, the 406 fallback, and an opt-in commit-graph.
- **SHA-1 and SHA-256 repos both exist (this repo is SHA-256):** never assume 40-character IDs in parsers, models, UI widths or fixtures.
- **No signed binaries:** an `.app` downloaded from the internet would be quarantined and blocked by Gatekeeper. Builds made from source on the user's Mac aren't, which is why we ship source only.

## References

- gh keyring notes: https://github.com/cli/cli/blob/trunk/docs/macos-keyring.md
- gh authentication: https://docs.github.com/github-cli/github-cli/authenticating-with-github-cli
- GraphQL limits: https://docs.github.com/en/graphql/overview/rate-limits-and-query-limits-for-the-graphql-api
- Helper tools in sandboxed apps: https://developer.apple.com/documentation/xcode/embedding-a-helper-tool-in-a-sandboxed-app
- What's new in SwiftUI (WWDC25): https://developer.apple.com/videos/play/wwdc2025/256/
- Foundation Models: https://developer.apple.com/foundation-models-framework/
- GitLens features: https://help.gitkraken.com/gitlens/gitlens-docs-home/
- XcodeGen: https://github.com/yonaskolb/XcodeGen
- swift-subprocess: https://github.com/swiftlang/swift-subprocess
