# M4: power features

Goal: make the app fast, keyboard-driven and integrated with the system. Use one branch per feature (`feat/<topic>`) and one PR each, as quangdvn.

## Steps

1. [x] ⌘K command palette: fuzzy search across inbox PRs, repos and commands, with recent items.
   → verify: store tests for ranking; real run
   - Done 2026-12-02 (`feat/command-palette`):
     - View ▸ Go to… (⌘K), or the toolbar's magnifying glass, opens a glass panel over the window (a solid `surface` under Reduce Transparency). It lists the inbox's pull requests (each once), the linked repositories, and the commands: inbox sections, Add Repository, Refresh, Setup, Settings, and a switch to each other account.
     - Ranking is fzf-style: in-order characters, scoring more at word starts and in runs, less across gaps; case and accents are ignored. Each query word may match the title or the subtitle (repository, #number, author, path). Ties go to recent items, then shorter titles.
     - With no query, the up to 8 most recent items come first, saved as IDs in `paletteRecents`.
     - Navigation (sidebar and the selected pull request per inbox section) moved into `AppModel.navigation`, so the palette, and later deep links and intents, can drive it.
     - Verified with:
       - 10 ranking and store tests;
       - real key events in a window: typing, ↑/↓, Return and Esc reach the palette, and the full `RootView` selects the chosen PR in its section;
       - light and dark snapshots;
       - a real run where navigation through the model selected a repository opened with `open -a`.
     - Pressing ⌘K in the real app wasn't possible: UI scripting is off, and Computer Use can't be turned on in an unattended chat.
2. [x] Global hotkey to show or hide the window, configurable by the user. If a package is needed, use sindresorhus/KeyboardShortcuts pinned `exact:`, after user approval.
   - Done 2026-12-02 (`feat/global-hotkey`), with no package: Carbon's `RegisterEventHotKey`, which needs no Accessibility permission. That's also what KeyboardShortcuts uses.
     - Settings ▸ Keyboard has a recorder, a real Button so it's focusable and works with VoiceOver.
       - A shortcut needs ⌘, ⌥ or ⌃, unless it's a function key.
       - Esc cancels and Delete removes.
       - The current hot key is paused while recording.
       - "Another app already uses …" appears on `eventHotKeyExistsErr`.
     - There's no default, so the app never takes a combination the user didn't choose. The shortcut is saved as `globalHotKey` {keyCode, modifiers, display}.
     - A press hides the app when it's in front with a window. Otherwise it unhides and opens the main window (through the menu-bar label's `openWindow`, so a closed window comes back) and activates the app.
     - Verified with:
       - 6 tests: recording rules, save and restore; the Carbon `kEventHotKeyPressed` event reaching only the controller whose ID it carries; a duplicate shortcut being reported; the recorder in a window (a plain letter rejected, ⌃⌥⌘F12 recorded, Esc keeps it, Delete removes it); light and dark snapshots.
       - A real run where the app registered a shortcut saved with `defaults write` at launch (`hotkey: registered ⌃⌥⌘F12`).
     - Not verified: pressing the shortcut in the real app. This machine doesn't allow input injection (`CGPreflightPostEventAccess` is false, Accessibility isn't trusted).
3. [x] App Intents and App Shortcuts: "Open pull request" and "Show review requests" (Spotlight and Shortcuts).
   - Done 2026-12-02 (`feat/app-intents`):
     - `App/AppIntents.swift` holds both intents, both with `supportedModes = .foreground`:
       - `OpenPullRequestIntent` takes a `PullRequestEntity`.
       - `ShowReviewRequestsIntent` returns the count with a dialog.
     - `PullRequestEntity`'s ID is the PR's `another-git-ui://pr/…` link. Suggestions come from the inbox, and text search uses the palette's ranking.
     - `AnotherGitUIShortcuts` provides two App Shortcuts with phrases.
     - The model reaches the intents through `AppDependencyManager`. The logic is in AppState (`pullRequests(matching:)`, `showReviewRequests()`, `DeepLink.url`), and `model.openMainWindow` reopens a closed window.
     - Verified with:
       - 4 AppState tests;
       - the built app's `Metadata.appintents/extract.actionsdata`, which lists both actions, the entity and both shortcuts with their phrases;
       - linkd indexing the bundle at launch.
     - Found: linkd rejects an ad-hoc build at run time ("Unable to get teamId … Rejecting invalid client due to requiresValidatedBundle"), so running the actions needs a team-signed build. Added the opt-in `Config/Signing.xcconfig` with `#include? "Local.xcconfig"` (git-ignored; example included). The default is still ad hoc.
     - Not verified: running an action. There's no signing identity on this machine, and `shortcuts run` only runs user shortcuts.
4. [x] Deep links: URL scheme `another-git-ui://` (`/pr/<owner>/<repo>/<n>`, `/repo?path=<path>`) handled with `onOpenURL`.
   - Done 2026-12-02 (`feat/deep-links`):
     - The URL type is in `project.yml`. `DeepLink` parses both forms strictly: owner and name characters are checked, the number must be positive, and the path must be absolute (`~` is expanded).
     - `AppModel.open(_:)` handles both:
       - A PR already in the inbox (owner and name compared case-insensitively) is selected in its section.
       - Any other PR is looked up with the selected account (`pullRequestSummary`, 1 point, the inbox's fields) and shown by itself (`SidebarItem.pullRequest`).
       - A linked repository (matched by realpath) is selected. An unlinked folder returns `confirmRepository`, and RootView asks "Add this repository?" before git runs there, because any app or web page can send a link.
       - Failures show "Couldn't open the link".
     - Verified with:
       - 7 tests: parsing and rejects; inbox hit; lookup with the selected account's token; failed lookup; no account; linked vs unlinked, with no git command run before confirmation;
       - 2 GitHubAPI tests;
       - a real run: a cold `open "another-git-ui://pr/quangdvn/another-git-ui/20"` launched the app through LaunchServices and logged `deep-link: pull request looked up` and `pull-request: loaded files=10`; an unlinked `repo?path=` logged `asking first`; once the folder was linked, the same link selected it.
5. [x] AI summaries with Foundation Models: "Explain this PR / commit" from the diff and description.
   - Check `SystemLanguageModel.default.availability`.
   - On-device by default; server models only with an explicit opt-in.
   - For long diffs, summarize per file and then combine.
   → verify: unit tests with a fake model protocol; a real run on a sample PR
   - Done 2026-12-02 (`feat/ai-summaries`):
     - The new `Summaries` module has a `TextModel` protocol, `Summarizer` and `FoundationTextModel`.
       - A change that fits goes in one request.
       - A longer one is packed into at most 8 parts (whole files; a file too big is cut short; files past the limit are named only), each summarized, then combined.
       - Answers are capped at 200 tokens per part and 450 for the final summary. Bullets are tidied.
     - "Explain" appears on PRs and commits.
       - `SummaryStore` lives on `PullRequestStore` and `CommitStore`, using `bodyText` added to the PR detail query.
       - A card shows progress, then the summary (inline Markdown, "Check:" bullets highlighted, copy, again), or why it can't run.
       - A commit's summary is cancelled when its view goes away.
     - On device only. `PrivateCloudComputeLanguageModel` needs a managed entitlement (`ModelManagerError 1046` without it), so the "server models only with an opt-in" rule holds automatically: nothing leaves the Mac.
     - Verified with:
       - 7 Summarizer tests with a fake model;
       - 3 store tests, including a PR end to end through the fake transport;
       - snapshots;
       - live runs with the real model: commit `0be8c60` (14 files, 4 parts plus combine) in 86 s; PR #24 (12 files) in 49 s; PR #21 (14 files) in 66 s; PR #8 (1 file, one request) in 6 s.
     - Clicking "Explain" in the app wasn't possible (no UI scripting). The live test drives the same `PullRequestStore.explanation`.
6. [x] GHES and GHE.com hosts: endpoints as in skill `github-api`; accounts still come from gh.
   - Done 2026-12-02 (`feat/ghes-hosts`):
     - The endpoints were already right from M1 (`GitHubHost`).
     - GHES now gets `X-GitHub-Api-Version: 2022-11-28`. Per GitHub's GHES docs, a version a server doesn't include gets a 400.
     - `AccountsStore.account(forHost:)`.
     - Pull request stores are routed by the PR's own host. Before, the shown account was always used, so a GHES PR would have gone to github.com with the wrong token.
     - Deep links and App Intent IDs take `?host=` (validated DNS name; `github.com` normalized away), and a host without a gh account says to run `gh auth login -h <host>`.
     - The check-out plan matches remotes on the PR's host. PR descriptions resolve relative links against the PR's own page.
     - Verified with:
       - 4 tests: a GHES PR opened while a github.com account is shown sends lookup and detail to `https://git.example.com/api/graphql` with the GHES account's token, and a GHE.com one goes to `https://api.acme.ghe.com/graphql`; host links and rejects; a host without an account;
       - per-host endpoint and API version tests;
       - the live API suite still green on github.com (8 tests, both accounts).
     - Not verified live: this machine's gh has only github.com accounts.
7. [x] Performance and accessibility pass:
   - Instruments (Time Profiler, Allocations) on the inbox, graph and diff views.
   - VoiceOver labels.
   - Done 2026-12-02 (`feat/perf-a11y`):
     - Time Profiler (`xctrace record --attach`, Release app):
       - The workload: launch plus inbox; git/git's graph (500 commits, 13 columns, 231 ms); this repository's tip-commit diff, highlighted (79 ms); rust#166833 (571 files, 1,958 ms, network-bound).
       - 0 potential hangs. The main thread spent 1.4 s of CPU over 24 s, almost all of it in SwiftUI and AppKit.
       - Our code took about 100 ms, mostly compiling tree-sitter queries the first time each language is used: 98 ms in Release, ~680 ms in Debug, on the highlighter's background actor. No change needed.
     - Memory: 98 MB footprint after all of it. `leaks` found 14 objects (448 bytes), all `_NSMenuIntelligentAssistantConfiguration` from AppKit, none ours.
     - Scrolling (`ScrollPerformanceTests`, opt-in with `AGUI_GIT_PERF_REPO`; real rows in an offscreen window):
       - The graph over 2,000 git/git rows: 3.1–3.4 ms median and 4.2–5.2 ms p95 a frame at two rows a frame. This closes M3's open check.
       - A 3,907-line highlighted diff: 11–13 ms median and 16–19 ms p95 at three lines a frame, mostly SwiftUI text layout. A diff row costs about twice a graph row; `.textSelection` accounts for ~20% and attributed syntax text ~10%. Each 1,000 lines adds ~1.2 ms a step.
       - Kept SwiftUI: by the conventions' rule there's no measured lag that would justify switching to NSTableView.
     - VoiceOver:
       - Each diff line is one element ("Added line 13: …"), with Comment as an action.
       - Each blame line is one element, with the commit as its value and Open Pull Request and Copy Commit ID as actions.
       - Graph rows carry the button and selected traits. File headers say whether they're collapsed or expanded.
       - The change badge and check icons are labeled, and so are the copy-commit-ID and swap buttons.
     - Not verified: VoiceOver itself. There's no UI access, and SwiftUI builds no accessibility tree in a test process. Covered by a label test and the build.
