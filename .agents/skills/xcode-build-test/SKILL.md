---
name: xcode-build-test
description: Use when building, testing, running or visually checking the macOS app from the command line - XcodeGen generation, swift test and xcodebuild, launching the app, reading unified logs, rendering SwiftUI snapshots to PNG, and fixing common toolchain errors.
---

# xcode-build-test

## Toolchain (checked 2026-12-01)

- Xcode 27.2 (27B52) is at `/Applications/Xcode.app`, with the macOS 27.2 SDK and Swift 6.4.2. First-launch setup and the license agreement are already done.
- `xcode-select -p` still points at `/Library/Developer/CommandLineTools`. Export `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` in every shell, or ask the user to run `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer` once. Agents never run sudo.
- XcodeGen (`brew install xcodegen`; 2.49.0 at the time of writing):
  - `project.yml` is the source of truth; the generated `AnotherGitUI.xcodeproj` is gitignored.
  - Run `xcodegen generate` after editing `project.yml` or adding/removing top-level folders.

## Commands (repo root)

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodegen generate
swift test --package-path Packages/AnotherGitUIKit          # fast and headless: run this first
xcodebuild -project AnotherGitUI.xcodeproj -scheme AnotherGitUI \
  -destination 'platform=macOS' -derivedDataPath .build/xcode -quiet build   # or: test
open .build/xcode/Build/Products/Debug/AnotherGitUI.app     # launchd env, same as Finder
osascript -e 'quit app "AnotherGitUI"'
```

- Filter tests: `swift test --filter GHAuthTests`, or `xcodebuild … -only-testing:AnotherGitUITests/<Suite>`.
- On failure, re-run without `-quiet` and grep for `error:` and `warning:`. Treat new warnings in our code as failures.
- SwiftPM:
  - Resolution problems: `xcodebuild -resolvePackageDependencies -project AnotherGitUI.xcodeproj`.
  - Packages with macros or plugins in CLI builds: add `-skipMacroValidation -skipPackagePluginValidation`.
- Local runs are ad-hoc signed (`CODE_SIGN_IDENTITY = "-"`, "Sign to Run Locally"). Developer ID signing is only for releases (skill `macos-release`).

## Verify behaviour (required before calling anything "done")

- **Logs:** code logs through `Logger(subsystem: "io.github.quangdvn.AnotherGitUI", category: …)`. Read them with:
  `log show --last 5m --info --debug --style compact --predicate 'subsystem == "io.github.quangdvn.AnotherGitUI"'`
  Use `log stream` with the same predicate while you exercise the app.
- **Snapshots:** in a `@MainActor` test:
  - Render the view with `ImageRenderer(content: view.frame(width: 900, height: 600))`.
  - Write `nsImage` as a PNG to `$TMPDIR` and open it with the image viewer tool to check the layout.
  - AppKit-backed views (e.g. STTextView) don't render through ImageRenderer. Host them in an `NSView` and use `cacheDisplay(in:to:)`.
- **UI flows:** add an XCUITest target only when a plan step asks for one.

## Common errors

| Error | Fix |
|---|---|
| `xcodebuild requires Xcode, but active developer directory … CommandLineTools` | export `DEVELOPER_DIR` |
| `no such module 'Testing'` or XCTest missing | wrong toolchain: export `DEVELOPER_DIR` |
| strict-concurrency errors | fix the isolation (`@MainActor`, `actor`, `Sendable`); use `@unchecked Sendable` or `nonisolated(unsafe)` only with a comment that proves it is safe |
| app launched with `open` can't find `gh` | expected (launchd PATH); see skill `gh-auth` |
