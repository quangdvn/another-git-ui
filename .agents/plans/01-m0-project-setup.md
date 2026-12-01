# M0: project setup

Goal: an app skeleton that agents can build and test entirely from the CLI, plus a setup-check screen showing whether gh is installed and signed in.
Branch: `m0-project-setup`, with a PR to `main` opened as quangdvn. Skills: `xcode-build-test`, `swift-app-conventions`, `gh-auth`.

## Steps

1. [x] Toolchain: the owner ran `xcode-select -s /Applications/Xcode.app/Contents/Developer` and installed XcodeGen (2026-12-01).
   → verified: `xcodebuild -version` reports Xcode 27.2 (27B52); `xcodegen --version` reports 2.49.0
2. [x] Create `Packages/AnotherGitUIKit/Package.swift`:
   - `// swift-tools-version: 6.2` or newer, and `platforms: [.macOS(.v26)]`
   - Swift 6 language mode
   - M0 targets: `Shell`, `GHAuth`, `AppState` (the setup-check store; stores live there per skill `swift-app-conventions`), `AppUI`, plus `ShellTests`, `GHAuthTests`, `AppUITests`
   - Dependency: `swiftlang/swift-subprocess`, pinned `exact: "1.0.2"` (the latest 1.0.x on 2026-12-01)
   → verify: `swift build --package-path Packages/AnotherGitUIKit`
3. [x] Write `project.yml` (XcodeGen) for app target `AnotherGitUI`:
   - Bundle id `io.github.quangdvn.AnotherGitUI`, display name "Another Git UI"
   - `App/` as a synced folder; deployment target macOS 26.0
   - `SWIFT_VERSION: 6`, `ENABLE_HARDENED_RUNTIME: YES`, `ENABLE_APP_SANDBOX: NO`, `CODE_SIGN_IDENTITY: "-"`
   - An entitlements file without `com.apple.security.app-sandbox`
   - `MARKETING_VERSION: 0.1.0`, `CURRENT_PROJECT_VERSION: 1`
   - Depends on the local package product `AppUI`
   → verify: `xcodegen generate`, then `xcodebuild … build` succeeds
4. [x] `Shell` module:
   - `CommandRunner` protocol
   - `SubprocessRunner`: args array, env, cwd, timeout, cancellation; stdout both as `Data` and as an async record stream; stderr captured
   - `FakeCommandRunner` for tests
   → verify: tests cover a timeout, a non-zero exit, more than 1 MB of output without deadlock, and cancellation
5. [x] `GHAuth` setup-check part (skill `gh-auth`):
   - `GhLocator`: Settings path, then login shell, then known paths
   - `GhAccounts.status()`, decoding `gh auth status --json hosts`
   → verify: fixture tests for multiple accounts, an error state and gh missing. The opt-in live test `AGUI_LIVE=1 swift test --package-path Packages/AnotherGitUIKit --filter GHAuthLiveTests` lists the real accounts (logins only)
6. [x] App shell:
   - `@main` app with a single `Window` (placeholder `NavigationSplitView`; a single window, so "Open" in the menu bar focuses it instead of opening another), a `Settings` scene (gh path override) and a placeholder `MenuBarExtra`
   - `SetupCheckView` in `AppUI` showing the gh path and version and each account's state, or the command that fixes the problem
   - Design per CR-01: `Theme` tokens plus `Card`, `Pill` and `CommandChip` in AppUI, and an `AccentColor` asset (`#C6613F`) in the App target
   → verify:
     - Launched with `open`, the app logs `setup-check: gh=/opt/homebrew/bin/gh accounts=2`.
     - Snapshot PNGs of `SetupCheckView` with fixture data look right in light and dark.
7. [x] Repo hygiene: add a short `README.md` (what it is; requires macOS 26+ and gh; build commands; MIT license). Leave the agent rules in `.gitignore` intact.
   → verify: `git status` is clean after a build (no generated files tracked); `git check-ignore -v .agents/github_copilot/CONTINUITY.md` matches, and `.agents/plans/` is tracked
8. [x] Push the branch and open the PR: `GH_TOKEN="$(gh auth token -h github.com -u quangdvn)" gh pr create --base main --fill`. After verification, squash-merge it with `gh pr merge --squash --delete-branch` (same `GH_TOKEN`).

## Done when

- `xcodegen generate && swift test --package-path Packages/AnotherGitUIKit && xcodebuild … build test` is green, with zero warnings in our code.
- The app, launched with `open` (the same environment as Finder), finds gh and lists both accounts.
- The PR is merged, the ledger is updated and the checkboxes are ticked.

## Notes

- **Pinning:** keep remote package dependencies in the local package only, pinned `exact:`. Commit `Packages/AnotherGitUIKit/Package.resolved`. This keeps `swift test` and Xcode on the same versions even though the generated `.xcodeproj` (and its own `Package.resolved`) is gitignored.
- **Unknown XcodeGen keys:** look them up in https://github.com/yonaskolb/XcodeGen/blob/master/Docs/ProjectSpec.md; don't guess.
