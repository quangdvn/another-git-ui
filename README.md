# Another Git UI

A lightweight, native macOS app that reuses your [GitHub CLI](https://cli.github.com) login to show your GitHub work (review inbox, pull requests, checks) and your local git history (commit graph, file and line history, blame). Think GitLens, but outside the editor.

> **Status:** early development. M0 (project setup and the gh setup check) is done; the inbox, PR review and history views come next. No binaries are published, so build it from source.

## Requirements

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

Add `-configuration Release` for an optimized build in `.build/xcode/Build/Products/Release/`. Builds are signed ad hoc ("Sign to Run Locally"), which is all a Mac needs to run an app you built yourself. Only the Shortcuts and Spotlight actions need more (see below).

## How it uses your gh login

- The app runs `gh auth status --json hosts` to list your accounts, and later `gh auth token` to read a token. Both run with your existing gh setup.
- Tokens are kept in memory only: never written to disk, caches or logs.
- The app never switches, adds or removes gh accounts.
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

- **⌘K** (View ▸ Go to…) opens a palette that finds inbox pull requests, linked repositories and commands as you type. ↑ and ↓ move, Return opens, Esc closes. With nothing typed, your recent picks come first.
- **Show or hide the app from any app:** record a shortcut in **Settings ▸ Keyboard**.
  - It's off until you choose one, so it never takes over a shortcut you already use.
  - It's a Carbon hot key, so macOS doesn't ask for Accessibility permission.

## Links

- `another-git-ui://pr/<owner>/<repo>/<number>` opens a pull request. If it's in your inbox it's selected in its section; otherwise it's looked up with the account the app is showing.
- `another-git-ui://repo?path=<folder>` opens a linked repository. For a folder that isn't linked yet, the app asks before it runs git there, because any app or web page can send a link.
- From a terminal: `open "another-git-ui://pr/octo-org/app/42"`.

## Summaries

- **Explain**, on a pull request or a commit, writes a short summary with Apple Intelligence on this Mac. Nothing leaves the Mac.
  - A long change is read in parts first, so it can take up to a minute.
  - Summaries can be wrong, so check them against the diff.
- It needs Apple Intelligence turned on, in System Settings ▸ Apple Intelligence & Siri.

## Shortcuts and Spotlight

- **Open Pull Request** opens a pull request picked from your inbox. A shortcut that saves one keeps working after it leaves the inbox.
- **Show Review Requests** opens that section and says how many pull requests are waiting.
- macOS only runs an app's actions when the app is signed with a team. It rejects the default ad-hoc build ("Unable to get teamId" in the log).
  - To use the actions, copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig`, which git ignores, and set your team ID. A free Personal Team works.
  - Then run `xcodegen generate` and build again.

## Layout

- `project.yml`: the XcodeGen spec for the app target.
- `App/`: the thin app target (scenes, composition root, assets, `Info.plist`).
- `Packages/AnotherGitUIKit/`: the logic and UI, as the modules `Shell`, `GHAuth`, `Diff`, `Highlight`, `GitHubAPI`, `GitEngine`, `AppState` and `AppUI`, plus their tests.
- `.agents/`: plans, change requests and skills for AI-assisted development. Start with [AGENTS.md](AGENTS.md).

## License

[MIT](LICENSE)
