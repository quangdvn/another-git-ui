# Another Git UI

A lightweight, native macOS app that reuses your [GitHub CLI](https://cli.github.com) login to show your GitHub work (review inbox, pull requests, checks) and your local git history (commit graph, file and line history, blame). Think GitLens, but outside the editor.

[![CI](https://github.com/quangdvn/another-git-ui/actions/workflows/ci.yml/badge.svg)](https://github.com/quangdvn/another-git-ui/actions/workflows/ci.yml)

> **Status:** version 0.7. [Download the app](https://github.com/quangdvn/another-git-ui/releases/latest), or build it from source. `main` is heading for 0.8; the [roadmap](.agents/plans/roll-out-2/00-overview.md) shows what's done and what's next.

| | |
|---|---|
| ![The review inbox, in light mode](docs/images/inbox-populated-light.png) | ![A commit graph, in dark mode](docs/images/repository-dark.png) |
| ![The ⌘K palette, in light mode](docs/images/palette-rev-light.png) | ![A highlighted diff with a review thread, in dark mode](docs/images/diff-unified-dark.png) |

The screenshots come from the app's snapshot tests and use made-up data.

## What it does

- **Inbox:** review requests, your pull requests, assignments and mentions for the gh account you choose, with a count in the menu bar and optional notifications.
  - **Up Next** ranks them by what's blocking someone: ready to merge, blocked (and why), your reviews (oldest request first), replies to you, then the rest waiting. Pin a pull request to the top, or snooze it for a day, a week or until its next push.
  - Pull requests opened by coding agents (Copilot, Claude, Devin, Cursor, Jules, Codex) get a badge, and other apps' a "Bot" one. The **Agents** chip shows only the agents' pull requests, and says how many have waited more than a day.
- **Pull requests:**
  - the description, reviewers and checks;
  - each GitHub Actions run as a live job graph, with every job's steps and its log cut by step;
  - the diff, unified or split, with syntax highlighting, or only what changed since your last review;
  - the files in review order: code first, the most changed first, then tests, then generated files, vendored code and lockfiles, each with why, and how many other open pull requests change it;
  - review threads (reply, resolve, mark files viewed), grouped into people's, Copilot's (with its severity) and other bots', and a pending review with comments and suggestions;
  - reviewers' suggestions, applied to the branch in one commit;
  - Explain: a sentence under each file's name, and a summary written from them, on your Mac;
  - merge and auto-merge, and checking a pull request out into a worktree.
- **Local history:**
  - a commit graph for any clone, opening at HEAD, and each commit's changes;
  - Jump to HEAD, its upstream, the merge base, or any commit, ref or date, and focus on one branch and its upstream;
  - each branch's ahead/behind, HEAD's unpushed and unpulled commits, and each commit's size;
  - the uncommitted changes above HEAD, staged, not staged and untracked, read-only and with Explain;
  - links in commit messages: `#123`, `owner/repo#123`, commit IDs, URLs, and your own patterns (Settings ▸ Autolinks);
  - a search of the history: words, `author:`, `file:`, `after:`, `before:`, and `change:` for code added or removed; a question in plain words becomes a search, on your Mac;
  - tabs for the branches, tags, stashes, worktrees and contributors;
  - file and line history, and blame with the pull request behind each line;
  - a timeline of the repository's or a file's commits, a row per person, each dot sized by its change;
  - cleaning up branches whose pull request was merged or closed, and release notes for a range, to copy as Markdown;
  - comparing branches;
  - history and blame of a file on GitHub without a clone.
- **Everywhere:**
  - a ⌘K palette and a global show/hide shortcut;
  - opening a file in your editor at a line, from a blame, a history or a diff;
  - `another-git-ui://` links, also from your editor at the line you're on, and Shortcuts actions;
  - summaries written on your Mac;
  - GitHub Enterprise Server and GHE.com accounts.

## Download

Each [release](https://github.com/quangdvn/another-git-ui/releases/latest) has the app as `AnotherGitUI-<version>.zip`, which runs on both Apple silicon and Intel Macs.

- **What it needs:**
  - macOS 26 or later;
  - git: if it's missing, `xcode-select --install` installs the Command Line Tools;
  - the [GitHub CLI](https://cli.github.com), signed in: `brew install gh && gh auth login`.
  - Xcode isn't needed.
- **Install:** open the zip, then move **AnotherGitUI** to the Applications folder.
- **The first time you open it,** macOS blocks it, because Apple hasn't notarized it (see below). Allow it once:
  1. Open the app, and click **Done** when macOS says it couldn't verify it.
  2. In **System Settings ▸ Privacy & Security**, click **Open Anyway** next to the message about AnotherGitUI, then enter your password.
  - Some macOS 26 versions say the app "is damaged and can't be opened" instead, without Open Anyway. Then run `xattr -dr com.apple.quarantine /Applications/AnotherGitUI.app` in Terminal, and open it again.
- **Check the download (optional):** `shasum -a 256 AnotherGitUI-<version>.zip` prints the checksum in the release notes.
- **Updates:** the app doesn't update itself. Once a day it reads this repository's latest release on GitHub, without your token, and when a newer one exists, the app menu and **Settings › Updates** say so and link to it. Download it the same way. The same Settings switch turns the check off.
- **Why not the App Store, or no warning?**
  - The App Store requires the App Sandbox. This app runs gh and git, and gh reads its own settings, which the sandbox forbids.
  - Outside the store, an app opens without a warning only when it's signed with a Developer ID and notarized by Apple, which needs a paid Apple Developer account.
  - So releases are signed ad hoc, with the Hardened Runtime, like a build you make yourself.

## Requirements for building

- macOS 26 or later
- Xcode 27.2 or later, with `xcode-select` pointing at it
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`
- GitHub CLI, signed in: `brew install gh && gh auth login`

## Build and run

```sh
xcodegen generate                                   # creates AnotherGitUI.xcodeproj (not committed)
swift test --package-path Packages/AnotherGitUIKit  # fast, headless tests
xcodebuild -project AnotherGitUI.xcodeproj -scheme AnotherGitUI \
  -destination 'platform=macOS' -derivedDataPath .build/xcode build
open .build/xcode/Build/Products/Debug/AnotherGitUI.app
```

Builds are signed ad hoc ("Sign to Run Locally"), which is all a Mac needs to run an app you built yourself. Only the Shortcuts and Spotlight actions need more (see below).

## Install it locally

Build the Release configuration and copy the app to `/Applications`:

```sh
xcodegen generate
xcodebuild -project AnotherGitUI.xcodeproj -scheme AnotherGitUI -configuration Release \
  -destination 'platform=macOS' -derivedDataPath .build/xcode build
ditto .build/xcode/Build/Products/Release/AnotherGitUI.app /Applications/AnotherGitUI.app
```

- An app you build yourself has no quarantine flag, so Gatekeeper opens it without asking. It's signed ad hoc, with the Hardened Runtime.
- To update, quit the app, pull, then build and copy again.

## How it uses your gh login

- The app runs `gh auth status --json hosts` to list your accounts, and later `gh auth token` to read a token. Both run with your existing gh setup.
- Tokens are kept in memory only: never written to disk, caches or logs.
- The app never adds or removes gh accounts. Picking an account in the toolbar (it shows the account's avatar and login) changes only what the app shows, unless you turn on **Settings › Accounts › Also switch gh's active account**: then the app also runs `gh auth switch`, which changes the account gh uses in every terminal.
- Accounts on GitHub Enterprise Server or GHE.com work the same way: each pull request goes to its own server, with the account gh has there.
- If the app can't find `gh` when it's launched from Finder, set the path in **Settings**.

## Local repositories

- To add a repository, do any of the following:
  - Choose **Add Repository…** in the sidebar (⌘O).
  - Drop its folder on the sidebar or on the Dock icon.
  - Run `open -a "Another Git UI" <folder>`.
- The app only reads repositories with `/usr/bin/git` (`git -C <folder> …`), and saves only their paths. It never takes `index.lock`, runs your fsmonitor hook, or writes to a repository unless you ask it to.
- Large histories load a page at a time. A repository with a commit-graph shows its first page much faster. For git/git, the first page takes about 80 ms with a commit-graph and about 0.8 s without one.

## Keyboard

- **⌘K** (View ▸ Go to…) opens a palette that finds inbox pull requests, linked repositories and commands as you type, and in a repository its branches, tags, commits and files. ↑ and ↓ move, Return opens, Esc closes. With nothing typed, your recent picks come first.
- **⌘F** (Edit ▸ Search History…) in a repository puts the cursor in its history's search.
- **⌘J** (Jump…) in a repository goes to HEAD, its upstream, the merge base with the default branch, or a commit, ref or date you type.
- **Show or hide the app from any app:** record a shortcut in **Settings ▸ Keyboard**.
  - It's off until you choose one, so it never takes over a shortcut you already use.
  - It's a Carbon hot key, so macOS doesn't ask for Accessibility permission.

## Links

- `another-git-ui://pr/<owner>/<repo>/<number>` opens a pull request. If it's in your inbox it's selected in its section; otherwise it's looked up with the account the app is showing.
- `another-git-ui://repo?path=<folder>` opens a linked repository. For a folder that isn't linked yet, the app asks before it runs git there, because any app or web page can send a link.
- `another-git-ui://blame?line=<n>&path=<file>` opens a file's blame at that line, and `another-git-ui://history?line=<n>&path=<file>` the line's history (without `line`, the file's). `path` comes last, so a file name can hold `&` or `#`. A file whose repository isn't linked yet asks first, as above.
  - **Settings ▸ Editors** has a VS Code task and a JetBrains External Tool that send these links for the line you're on. It also picks the editor that **Open in …** uses, at the line, from a blame, a history or a diff.
- From a terminal: `open "another-git-ui://pr/octo-org/app/42"`.

## Summaries

- **Explain**, on a pull request or a commit, writes a short summary with Apple Intelligence on this Mac. Nothing leaves the Mac.
  - A change of several files is read a file at a time: each file gets a sentence, shown under its name in the Files tab, and the summary is written from them. A pull request of 25 files takes about 30 seconds.
  - Summaries can be wrong, so check them against the diff.
- It needs Apple Intelligence turned on, in System Settings ▸ Apple Intelligence & Siri.

## Shortcuts and Spotlight

- **Open Pull Request** opens a pull request picked from your inbox. A shortcut that saves one keeps working after it leaves the inbox.
- **Show Review Requests** opens that section and says how many pull requests are waiting.
- macOS only runs an app's actions when the app is signed with a team. It rejects the default ad-hoc build ("Unable to get teamId" in the log).
  - To use the actions, copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig`, which git ignores, and set your team ID. A free Personal Team works.
  - Then run `xcodegen generate` and build again.

## Troubleshooting

- **gh isn't found when the app is opened from Finder or the Dock:** apps don't get your shell's `PATH`. Set gh's path in **Settings ▸ GitHub CLI**, for example `/opt/homebrew/bin/gh`.
- **"GitHub rejected the token":** run `gh auth login -h <host>` in a terminal. The app notices the change by itself.
- **Pull requests from an organization are missing:** the organization uses SAML single sign-on, and gh's token isn't authorized for it yet. Authorize it on GitHub; the banner links there when GitHub says where.
- **A large repository opens slowly:** it has no commit-graph. Choose **Optimize…** in its banner, which runs `git commit-graph write --reachable`.
- **Explain says Apple Intelligence is off:** turn it on in System Settings ▸ Apple Intelligence & Siri.
- **Shortcuts can't run the app's actions:** the app needs a team-signed build. See Shortcuts and Spotlight above.

## Contributing

- Work on a branch (`feat/<topic>` or `fix/<topic>`) and open a pull request to `main`.
- Commit subjects follow [Conventional Commits](https://www.conventionalcommits.org): `feat:`, `fix:`, `perf:`, `docs:`, `test:`, `refactor:`, `chore:`.
- Before every pull request, run the `swift test` and `xcodebuild … build` commands above, and fix any new warning in our code. CI runs the same on every pull request, except one that only changes docs (Markdown, `.agents/`, `docs/`, the license).
- Tests that reach GitHub or Apple Intelligence are opt-in: `AGUI_LIVE=1 swift test --package-path Packages/AnotherGitUIKit --filter <suite>`.
- New views follow the design rules in [CR-01](.agents/plans/change-request/cr-01-claude-liquid-glass-design.md) and get light and dark snapshot tests.
- AI coding agents start from [AGENTS.md](AGENTS.md). The skills in `.agents/skills/` hold the project's verified facts.

## Layout

- `project.yml`: the XcodeGen spec for the app target. `Config/` holds its signing settings.
- `App/`: the thin app target (scenes, composition root, App Intents, assets, `Info.plist`).
- `Packages/AnotherGitUIKit/`: the logic and UI, as the modules `Shell`, `GHAuth`, `Diff`, `Highlight`, `GitHubAPI`, `GitEngine`, `Summaries`, `Workflows`, `AppState` and `AppUI`, plus their tests.
- `.github/workflows/ci.yml`: generates the project, runs the tests and builds the app on GitHub's Xcode 27 runner.
- `.agents/`: plans, change requests and skills for AI-assisted development. Start with [AGENTS.md](AGENTS.md).

## License

[MIT](LICENSE)
