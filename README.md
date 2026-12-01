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

Add `-configuration Release` for an optimized build in `.build/xcode/Build/Products/Release/`. Builds are signed ad hoc ("Sign to Run Locally"), which is all a Mac needs to run an app you built yourself.

## How it uses your gh login

- The app runs `gh auth status --json hosts` to list your accounts, and later `gh auth token` to read a token. Both run with your existing gh setup.
- Tokens are kept in memory only: never written to disk, caches or logs.
- The app never switches, adds or removes gh accounts.
- If the app can't find `gh` when it's launched from Finder, set the path in **Settings**.

## Layout

- `project.yml`: the XcodeGen spec for the app target.
- `App/`: the thin app target (scenes, composition root, assets).
- `Packages/AnotherGitUIKit/`: the logic and UI, as the modules `Shell`, `GHAuth`, `AppState` and `AppUI`, plus their tests.
- `.agents/`: plans, change requests and skills for AI-assisted development. Start with [AGENTS.md](AGENTS.md).

## License

[MIT](LICENSE)
