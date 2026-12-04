---
name: xcode-build-test
description: Use when building, testing, running or visually checking the macOS app from the command line - XcodeGen generation, swift test and xcodebuild, launching the app, reading unified logs, rendering SwiftUI snapshots to PNG, and fixing common toolchain errors.
---

# xcode-build-test

## Toolchain (checked 2026-12-01)

- Xcode 27.2 (27B52) is at `/Applications/Xcode.app`, with the macOS 27.2 SDK and Swift 6.4.2. First-launch setup and the license agreement are already done.
- `xcode-select -p` points at `/Applications/Xcode.app/Contents/Developer` (set by the owner on 2026-12-01). If a tool reports the Command Line Tools instead, export `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. Agents never run sudo.
- XcodeGen 2.49.0 is installed (Homebrew):
  - `project.yml` is the source of truth; the generated `AnotherGitUI.xcodeproj` is gitignored.
  - Run `xcodegen generate` after editing `project.yml` or adding/removing top-level folders.

## Commands (repo root)

```sh
xcodegen generate
swift test --package-path Packages/AnotherGitUIKit          # fast and headless: run this first
xcodebuild -project AnotherGitUI.xcodeproj -scheme AnotherGitUI \
  -destination 'platform=macOS' -derivedDataPath .build/xcode -quiet build   # or: test
open .build/xcode/Build/Products/Debug/AnotherGitUI.app     # launchd env, same as Finder
pgrep -lf AnotherGitUI.app/Contents/MacOS                    # then: kill <that pid>
```

- Quit with `kill <pid>` (literal PID from `pgrep`). `osascript … quit app` may trigger an Automation consent prompt.
- CI (`.github/workflows/ci.yml`):
  - GitHub's `xcode-27` runner (macOS 27) with `DEVELOPER_DIR=/Applications/Xcode_27.2.app/Contents/Developer`, because the image's default is 27.1.
  - `actions/checkout` must be v7 or later, which handles this SHA-256 repository. Pin it by SHA.
  - The window, hot-key and snapshot tests pass there, since the runner has a GUI session. A run takes about 7–10 minutes. It runs on pull requests and pushes to `main`, not on tags.
  - A pull request or push that only changes docs (`**/*.md`, `.agents/**`, `docs/**`, `LICENSE`) starts no run (`paths-ignore`, CR-19); only GitGuardian checks it, so merge once that passes. That's safe only while no branch protection or ruleset requires the check; if one ever does, move the skip into the job.
  - Read the results with `GH_TOKEN=… gh run watch <id> --exit-status`.
  - A job cancelled with "The job was not acquired by Runner of type hosted" is GitHub's runner capacity, not the code: `GH_TOKEN=… gh run rerun <id>` (2026-12-03).
- Filter tests: `swift test --filter GHAuthTests`, or `xcodebuild … -only-testing:AnotherGitUIKit/<Suite>`. The package test targets run in `xcodebuild test` through `scheme.testTargets` (`- package: AnotherGitUIKit/<Target>`). XcodeGen ignores `.entitlements` in the synced `App/` folder (it is not copied as a resource).
- Full suite: `swift test --package-path Packages/AnotherGitUIKit > $TMPDIR/agui-test.log 2>&1`, then count the `✘` lines (expect none) and add up the `Test run with N tests` lines.
- Opt-in tests (`.enabled(if:)` on these variables):
  - `AGUI_LIVE=1` reads GitHub, gh and the on-device model. `AGUI_SUMMARY_PR=<n>` (default #24, with `AGUI_SUMMARY_REPO=<owner/repo>` for another repository, read-only) and `AGUI_SUMMARY_COMMIT` pick what Explain's live tests read. The PR test prints the summary, the time and each file's sentence.
  - Writes, only to throwaway PRs in this repository: `AGUI_LIVE_WRITE=1 AGUI_SMOKE_PR=quangdvn/another-git-ui#<n>` (plus `AGUI_SMOKE_MERGE=1` to merge it), and `AGUI_LIVE=1 AGUI_LIVE_MERGE_PR=<n>`.
  - Local repositories: `AGUI_GIT_PERF_REPO=<repo>` for the `*PerformanceTests`, `AGUI_LIVE=1 AGUI_GIT_GIT=<git/git clone>` for jumps, `AGUI_NOTES_REPO=<clone of this repo>` for release notes. Give the git/git clone a commit-graph (`git commit-graph write --reachable`), and time in Release: `swift test -c release -Xswiftc -enable-testing --filter <suite>`.
- `xcodebuild test` prints "Executed 0 tests" because that is XCTest's counter. The Swift Testing results are the `✔ Test run with N tests` lines.
- On failure, re-run without `-quiet` and grep for `error:` and `warning:`. Treat new warnings in our code as failures. `appintentsmetadataprocessor … Metadata extraction skipped` is Xcode's note for apps that don't link App Intents, not our code.
- Incremental builds don't repeat a file's warnings, and compiler lines start with the path (`…/DiffTextView.swift:178:27: warning: …`). To prove zero warnings, run `find Packages/AnotherGitUIKit/Sources Packages/AnotherGitUIKit/Tests -name '*.swift' -exec touch {} +`, then `swift build --package-path Packages/AnotherGitUIKit --build-tests 2>&1 | grep -E 'warning:|error:'`. A filter like `warning: .*Sources/` matches nothing and once hid 5 Swift 6 isolation warnings (2026-12-02).
- SwiftPM:
  - Resolution problems: `xcodebuild -resolvePackageDependencies -project AnotherGitUI.xcodeproj`.
  - Packages with macros or plugins in CLI builds: add `-skipMacroValidation -skipPackagePluginValidation`.
- Local runs are ad-hoc signed (`CODE_SIGN_IDENTITY = -` in `Config/Signing.xcconfig`, "Sign to Run Locally"). That xcconfig ends with `#include? "Local.xcconfig"`, a git-ignored file where a contributor can set `DEVELOPMENT_TEAM`. Target settings in `project.yml` override xcconfig values, so keep signing settings out of `project.yml`. Verified 2026-12-01: Debug builds are signed without the runtime flag (`flags=0x2(adhoc)`, plus the debug dylib), and Release builds get `flags=0x10002(adhoc,runtime)`. Both launch.
- Install for daily use (verified 2026-12-02):
  - Build: `xcodebuild -project AnotherGitUI.xcodeproj -scheme AnotherGitUI -configuration Release -destination 'generic/platform=macOS' -derivedDataPath .build/xcode DSTROOT="$TMPDIR/AnotherGitUI.dst" install`.
  - Then quit the running copy (`kill <PID>`) and `rm -rf /Applications/AnotherGitUI.app` first: `ditto` merges into an existing bundle, so files from the older build would stay inside it.
  - Then `ditto "$TMPDIR/AnotherGitUI.dst/Applications/AnotherGitUI.app" /Applications/AnotherGitUI.app`, `lsregister -f /Applications/AnotherGitUI.app` and `codesign --verify --deep --strict /Applications/AnotherGitUI.app`. `lsregister -u` the build products, so links don't open them.
  - The result is universal (arm64, x86_64), ad hoc with the Hardened Runtime, about 24 MB, with no quarantine flag. LaunchServices then sends `another-git-ui://` links to it.
  - `DSTROOT=/` fails with "Cycle inside a single target", because the install root then contains the build folder.
- **App icon (CR-15).** `App/AppIcon.icon` is an Icon Composer document: `icon.json` plus SVG layers in `Assets/`. In `groups`, the first group is the frontmost.
  - Render any appearance without the GUI: `"/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool" App/AppIcon.icon --export-image --output-file x.png --platform macOS --rendition Default --width 1024 --height 1024 --scale 1`. The other renditions are `Dark`, `ClearLight`, `ClearDark`, `TintedLight` and `TintedDark`.
  - Icon Composer's window asks for its own license agreement on first launch. Accepting it is the owner's call.
  - Check a build with `assetutil --info …/Contents/Resources/Assets.car` and with `CFBundleIconName` in `Info.plist`.

## Verify behaviour (required before calling anything "done")

- **Logs:** code logs through `Logger(subsystem: "io.github.quangdvn.AnotherGitUI", category: …)`. Read them with:
  `log show --last 5m --info --debug --style compact --predicate 'subsystem == "io.github.quangdvn.AnotherGitUI"'`
  Use `log stream` with the same predicate while you exercise the app.
- **Snapshots:** in a `@MainActor` test:
  - Render the view with `ImageRenderer` (scale 2), inside `NSAppearance(named: .darkAqua / .aqua)?.performAsCurrentDrawingAppearance { … }` and with `.environment(\.colorScheme, …)`. `Theme` colors are dynamic `NSColor`s, so they need both.
  - Write `cgImage` as a PNG to `$TMPDIR/AnotherGitUI-snapshots/` and open it with the image viewer tool to check the layout.
  - These don't render through ImageRenderer: Liquid Glass controls (`.glass`/`.glassProminent` buttons leave an empty gap), `ScrollView`/`List`, and AppKit-backed views such as STTextView. Snapshot the content view without its scroll view, host AppKit views in an `NSView` and use `cacheDisplay(in:to:)`, and check glass in a real run. `ProgressView` doesn't draw either.
  - In `Snapshot.writeHosted`, a `LazyVStack` outside a scroll view draws only its first screen (use a `VStack`), and `.task` work doesn't finish within its 0.2 s: preload the data.
  - A `List`, even a `.sidebar` one, does draw through `Snapshot.writeHosted` (verified 2026-12-03, `sidebarGroupsRenderInLightAndDark`). Give the view a background: a transparent PNG hides dark-mode controls in the image viewer.
  - Diffs are AppKit text views (BF-02), so diff snapshots use `Snapshot.writeHosted(view, width:appearance:name:)`: an `NSHostingView` in an offscreen window, captured with `cacheDisplay`. It draws the `NSViewRepresentable` content that ImageRenderer leaves blank.
- **Real run without screenshots:** `CGWindowListCopyWindowInfo` (owner PID, bounds, on-screen) needs no Screen Recording permission. On macOS 26, `MenuBarExtra` registers with the system menu bar over XPC (the app log shows `com.apple.menubar:menu-xpc-client … Session activated`), so the app owns no layer-25 window.
- **Profiling from the command line:**
  - Launch the app with `open`, then `xcrun xctrace record --template 'Time Profiler' --attach <pid> --time-limit 24s --output x.trace`, and drive it with `open -a <app> <folder>` and `open another-git-ui://…`.
    - Don't use `--launch`: LaunchServices doesn't know that process, so `open -a` starts a second instance.
    - Saving takes up to a minute after the limit.
  - `xctrace export --input x.trace --xpath '/trace-toc/run[@number="1"]/data/table[@schema="time-profile"]'` gives rows with `tagged-backtrace`/`frame`/`binary`, which repeat as `ref="id"`. The same xpath with `potential-hangs` lists main-thread hangs.
  - Profile the Release build. tree-sitter's C code is about 7× slower in Debug.
  - `footprint <pid>` and `leaks <pid>` work on the Release app.
- **UI flows:** add an XCUITest target only when a plan step asks for one. Without UI scripting (System Events returns -1719, and Computer Use can't be turned on in an unattended chat), drive keyboard flows in-process:
  - Host the view, or the whole `RootView` through `NSHostingController`, in an offscreen `NSWindow` (`x: -4000`) and call `makeKeyAndOrderFront`. Spin `RunLoop.current.run(until:)` about 0.15 s between steps.
  - Send `NSEvent.keyEvent(…)` keyDown and keyUp through `window.sendEvent`. Use keyCode 125/126 with `NSDownArrowFunctionKey`/`NSUpArrowFunctionKey` and `[.function, .numericPad]` for the arrows, 36 `"\r"` for Return and 53 `"\u{1B}"` for Esc.
  - Verified 2026-12-02: a focused SwiftUI `TextField` passes ↑, ↓ and Esc to `.onKeyPress`, Return reaches `.onSubmit`, and `@FocusState` set in `onAppear` makes the field editor first responder even inside `NavigationSplitView`.
  - Clicks: the test process is never the active app, so a synthetic `leftMouseDown`/`Up` does nothing (a first click on an inactive window) unless the hosting view overrides `acceptsFirstMouse` to return true (`FirstMouseHostingView` in `GlobalHotKeyTests`).
  - `NSEvent.addLocalMonitorForEvents` only sees events sent with `NSApp.sendEvent`, not `window.sendEvent`.
- **Computer Use on the installed app** (2026-12-03): setting a SwiftUI `TextField`'s value through accessibility changes the field but not its binding, so a button that depends on it stays disabled; click the field and type instead. A popover such as Jump… is a window of its own: take its screenshot, click its field, then type. A row's context menu opens with `click(i, {mouseButton: "right"})` and reads as an `AXMenu` with its items (M8; in M7 a right-click opened nothing). `getAXState` lists a deep list's rows only with a `maxDepth` of 8 or more, and `maxChildren` must reach the header's later controls. In the Compare view, a `maxDepth` of 5 or more failed with "json error: invalid type: null, expected f64"; read it at 4 (2026-12-03).
  - Links (`open 'another-git-ui://…'`) with the installed app not running can launch another copy that registered the scheme: an old Debug build in `.build/xcode/Build/Products/Debug`, or the Release product beside it (2026-12-04). Unregister those first: `lsregister -u <that .app>`. `pgrep -fl AnotherGitUI` shows which copy runs.
  - Another app's modal alert, such as VS Code's prompt before it opens a file from a link, may be missing from `listApps` or listed as an untitled window with no accessibility tree. Clicks and keys sent to it report done but don't reach it. `sample <pid> 1` showing `NSAlert runModal` on the main thread confirms one is up (2026-12-04). Then ask the owner to answer it; never quit the app.
  - To check "Open in Visual Studio Code" meanwhile, launch this app with `open --env VSCODE_PORTABLE=<empty temporary folder> -a /Applications/AnotherGitUI.app`: the `code` it runs then starts a separate VS Code. Quit that one and delete the folder afterwards.
  - Accessibility elements aren't built in-process (`NSHostingView` reports a bare AXGroup), so `accessibilityPerformPress` can't stand in for a click.
  - Carbon hot keys: send the event macOS would send (`CreateEvent` with `kEventClassKeyboard`/`kEventHotKeyPressed`, `SetEventParameter` with a `typeEventHotKeyID`, then `SendEventToEventTarget` to `GetApplicationEventTarget()`). Registering the same combination twice in one process returns `eventHotKeyExistsErr`.
  - Pressing keys in the real app isn't possible on this machine: `CGPreflightPostEventAccess()` and `AXIsProcessTrusted()` are false, so `CGEvent.post` is dropped.
- **Real run by System Events** (2026-12-05, from the Claude Code terminal; the Computer Use route below was the Copilot agent's): `osascript -e 'tell application "System Events" to click at {x, y}'` clicks an app's buttons by screen point (screenshot pixels ÷ 2 for a 2× display, then × the displayed scale if the image was shrunk), although its accessibility tree reads empty (`entire contents` gives 0). Typing keys wasn't tried. It returns the element it hit, which shows the click landed. Raise the app with `tell application "System Events" to set frontmost of process "AnotherGitUI" to true` (`open -a` doesn't raise it over VS Code every time). `screencapture -x` then `sips -c <h> <w> --cropOffset <y> <x>` crops what to read. The app's log needs `/usr/bin/log`, since zsh's `log` is a builtin. To prove a fix, run the same sequence on the unfixed build first (a worktree of `main`, `xcodegen generate`, the install command above, kept beside the fixed `DSTROOT`), with `git status` beside what the app shows; a probe file in the repository and an empty commit undone with `git reset --soft HEAD~1` are enough.
  - `xcodebuild … test` hangs at 0% CPU in an agent's sandboxed shell on `GitEngineTests/RepositoryWatcherTests` (FSEvents never arrive); it passes under `swift test` and in CI. Add `-skip-testing:GitEngineTests/RepositoryWatcherTests` there, and say so.
- **Real runs share the owner's app** (M7–M9):
  - The owner uses `/Applications/AnotherGitUI.app` while you test. A Computer Use action that returns "interrupted", or a focus-guard rejection, means they're active: wait about 45 s, read the state again, retry once.
  - Put back what you change (appearance, pane focus, Order menus, the selected place, linked repositories). Revert edits made for the run before `git add`: `git add -A` once committed them.
  - `defaults write io.github.quangdvn.AnotherGitUI place "repository:<path>"` sets the place the app reopens at launch (how BF-21 was reproduced).
  - Computer Use:
    - Bind by path and window, `cua.getApp({windowId, app: "/Applications/AnotherGitUI.app"})`, since the bundle ID matches every build. Window IDs change on each launch. With the owner on another Space, `cua.getApp("/Applications/AnotherGitUI.app")` still binds. After many bindings, or "window no longer belongs to the approved app", run `exec_js_reset` and bind again.
    - Select sidebar rows with `pressKey("Down", {elementIndex: <outline>})`. Open a menu picker with `click`, then `performSecondaryAction(<item>, "AXPick")`. Click the ⌘K field before typing.
    - Where `getAXState` fails with "expected f64", take a screenshot and click by coordinates (left clicks only).
    - It can't hover or reach the menu bar and Dock; open Settings with `pressKey("cmd+,")`.
    - Custom accessibility actions aren't listed as "Secondary Actions", and menus open as windows of their own.
- **Test defaults:** `removePersistentDomain(forName:)` empties a suite but leaves its plist in `~/Library/Preferences`. Name each suite after its test (no UUIDs), and empty it first, so the number of files stays fixed.

## Common errors

| Error | Fix |
|---|---|
| `xcodebuild requires Xcode, but active developer directory … CommandLineTools` | export `DEVELOPER_DIR` |
| `no such module 'Testing'` or XCTest missing | wrong toolchain: export `DEVELOPER_DIR` |
| strict-concurrency errors | fix the isolation (`@MainActor`, `actor`, `Sendable`); use `@unchecked Sendable` or `nonisolated(unsafe)` only with a comment that proves it is safe |
| app launched with `open` can't find `gh` | expected (launchd PATH); see skill `gh-auth` |
| `Undefined symbols … _tree_sitter_<lang>_external_scanner_*` | the grammar's manifest adds `src/scanner.c` only if a relative `FileManager.fileExists` check passes, which fails when it is a dependency. Pin a release that lists `scanner.c` in `sources` (why JavaScript, Python and YAML are pinned to older releases) |
| `com.apple.appintents … Code=4097` errors in the unified log of a Debug run | linkd rejects ad-hoc builds: `log show --predicate 'process == "linkd"'` shows "Unable to get teamId … Rejecting invalid client due to requiresValidatedBundle". The intents are still extracted (`Contents/Resources/Metadata.appintents/extract.actionsdata`) and indexed, but they only run in a team-signed build. Set one in the git-ignored `Config/Local.xcconfig` (see `Config/Local.xcconfig.example`) |
