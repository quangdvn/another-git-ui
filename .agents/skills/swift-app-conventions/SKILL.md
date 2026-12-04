---
name: swift-app-conventions
description: Use when writing or reviewing Swift/SwiftUI code in this repo - module boundaries, Swift 6 concurrency and state patterns, dependency injection for tests, AppKit bridging, performance rules for large lists and diffs, logging and privacy.
---

# swift-app-conventions

## Modules (`Packages/AnotherGitUIKit`, each created when first needed)

| Module | Owns | Depends on |
|---|---|---|
| `Shell` | async process runner (swift-subprocess): env, timeouts, cancellation, streaming | — |
| `GHAuth` | locating gh, accounts, token provider, config-dir watcher | `Shell` |
| `Diff` | unified-diff hunks, line numbers, split pairing (shared by GitHub patches and `git diff`) | — |
| `Highlight` | tree-sitter grammars and their bundled queries; syntax tokens for code and diff lines (`SyntaxHighlighter` actor) | `Diff` |
| `GitHubAPI` | transport, REST/GraphQL requests, models, ETag store, rate limits | `Diff` |
| `GitEngine` | git commands and parsers | `Shell` |
| `Summaries` | "Explain": prompts, a sentence per file then a summary from them (`FileSummaries.swift`), the `TextModel` protocol and its Foundation Models adapter | `Diff` |
| `Workflows` | GitHub Actions workflow files read with tree-sitter's YAML grammar (`jobs`, `needs`, matrices, called workflows), a run's job graph, and a job log cut by step (CR-20) | `GitHubAPI` |
| `AppState` | `@Observable` stores, use cases, on-disk cache | `GHAuth`, `GitHubAPI`, `GitEngine`, `Summaries`, `Workflows` |
| `AppUI` | SwiftUI views and AppKit bridges | `AppState` |

- The app target (`App/`) holds only `@main`, the scenes, the composition root (where the real implementations are built), assets, Info.plist and entitlements.
- Dependencies point downward only. Only `AppUI` and the app target import SwiftUI or AppKit.

## Concurrency and state

- Swift 6 language mode with complete strict concurrency, and zero warnings.
- UI state lives in `@Observable @MainActor final class …Store`. The owning view holds the store in `@State`; children receive it through init or `@Environment`.
- Services are `actor`s or `Sendable` structs. Models are `Sendable` value types, and `Codable` when they cross the API or cache boundary.
- Load view data with `.task(id:)`, which cancels automatically, and pass cancellation on to requests and child processes.
- Don't use `Task.detached`, GCD or Combine in new code unless an Apple API requires it.
- A cancelled task's `for try await` over an `AsyncThrowingStream` ends without throwing. Code after the loop that reports the work done (M8's search windows) must check `Task.checkCancellation()` first.
- `.task(id:)` cancels the old task when the ID changes, but the store call it made may still finish. Give such loads a generation counter: keep a result only while its key is current, and clear the loading flag only for the latest generation (M9 reviews).
- Swift 6.4 compiler quirks met here:
  - `Mutex` is noncopyable: keep it in a `final class …: Sendable`. One holding `[String: Any]` fails region isolation; store `Data`.
  - Statics read from `@Sendable` closures or a `Canvas` renderer, or passed as function values, need `nonisolated`: a View or a `@MainActor` suite isolates them. Closures captured by `@Sendable` fakes need an explicit `@Sendable` type.
  - A `nonisolated static func … async` runs off the main actor: the package doesn't enable `NonisolatedNonsendingByDefault`.
  - `Binding(get:set:)` needs a `@Sendable` setter; use a Button or a `@State` flag. `@Entry` with a closure type warns; wrap the closure in an `Equatable` struct.
  - A `@MainActor` child closure in `withTaskGroup` crashed the region-isolation checker (run that work in sequence), and a long `map`-built closure crashed the type checker ("failed to produce diagnostic"; give it an explicit type).
  - `try` and `await` can't sit in a ternary or right of `&&`: compute first. A local named like the function that sets it (`async let changes = changes(…)`) fails: rename it. A case named `none` clashes with `Optional.none`: write `RepositoryAccess.none`.
  - `"\r\n"` is one `Character`, but `components(separatedBy: "\n")` splits it: cut patches as bytes.
  - `NSAccessibilityElement` overrides are nonisolated: capture values, then `MainActor.assumeIsolated`.
- Foundation Models (checked 2026-12-02 on macOS 27.2):
  - The on-device model has an 8,192-token context. It reads about 400 tokens/s and writes much more slowly, so cap answers with `maximumResponseTokens`.
  - Use a new `LanguageModelSession` per request.
  - A small model follows a short example of the answer's form better than rules or placeholders, which it copies as labels.
  - For an answer with a shape, such as a search's parts (M8), use guided generation (`@Generable`), not text. Asked for text, it wrote `git log` commands and made-up qualifiers. Optional fields stay empty too often, and required ones get made-up values. So use non-optional fields that are empty when unused, then keep only values the question names. Dates need a time word in it.
  - `PrivateCloudComputeLanguageModel` reports `.available` but fails with `ModelManagerError 1046`. It needs a managed entitlement Apple grants to eligible teams, so a build from source can't use it.
  - Live checks: `AGUI_LIVE=1 swift test --filter "SummarizerLiveTests|SummaryLiveTests|SearchQuestionLiveTests"`.
  - Measured 2026-12-05 (M9 step 6 research) on `SystemLanguageModel.default.variant` `coreAdvanced3` ("AFM 3 Core Advanced"; the other variant is `core3`). It has guided generation, tools and vision, but no reasoning:
    - **Speed:**
      - A request costs 0.35 s, and writing costs about 28 ms a token.
      - Reading the input gets slower as it grows: 0.9k tokens take 1.2 s, 2.8k take 3.8 s, 5.5k take 10.4 s. So several small requests beat one packed request.
      - Sessions share no cached prefix, and `prewarm` changes nothing once the model is warm.
      - Two sessions at once are about 11% faster; four are no better.
    - **Context:** before macOS 27, `contextSize` returns 4,096. Bytes ÷ 3 overestimates tokens by 14% on average, but underestimates some files by up to 11%. `tokenCount(for:)` (macOS 26.4+) takes about 110 ms a call.
    - **Guardrails:** the default ones refused a packed request of up to 7k tokens reading a token-revocation PR's code, while the same files passed one per request ("May contain unsafe content"). For summaries, use `SystemLanguageModel(guardrails: .permissiveContentTransformations)`, which covers text answers only.
    - **macOS 27 additions:**
      - `session.usage` (input, cached and output tokens);
      - `ContextOptions(reasoningLevel:)`;
      - `LanguageModelError`, which replaces the deprecated `GenerationError` cases;
      - `.rateLimited`, which an app in the background can get.
- C callbacks (Carbon hot keys, as in `GlobalHotKey.swift`):
  - Use a file-scope function, which is nonisolated, and pass `Unmanaged.passUnretained(self).toOpaque()` as its user data.
  - Inside it, call `MainActor.assumeIsolated`. Carbon delivers on the main thread.
  - Read only `nonisolated let`s or `nonisolated static let`s before that call.
  - Unregister in an `isolated deinit`.

## Testability

- Put every side effect behind a protocol injected at the composition root: `CommandRunner`, `HTTPTransport`, `Clock`, `FileStore`.
- Unit tests use fakes and recorded fixtures, with no network, gh or git. Live smoke tests are opt-in through `AGUI_LIVE=1`.
- Use Swift Testing (`import Testing`, `@Test`, `#expect`, `#require`). Write parameterized tests for parsers.
  - A `#require` inside a `#require` is a macro recursion error. Memberwise initializers are internal, so tests that build such models need `@testable import`.
- Prove each bug fix's test: back the file up to `$TMPDIR`, undo the fix (with Python for regex edits; BSD `sed` has no `\b`), run that one test and see it fail, then restore.

## UI

- Layout: `NavigationSplitView` with a sidebar (Inbox sections, Repositories), a content list, and a detail pane (PR or commit). Use system materials and SF Symbols.
- Keyboard first: every primary action is a menu command (`.commands`) with a shortcut.
- Large data:
  - Use `List`/`LazyVStack` with stable ids and no `AnyView`.
  - Build display strings and diff layouts off the main actor.
  - Page or stream; never load everything up front.
- Input a pull request's author writes, such as its head's `.gitattributes` (M9's review order), is untrusted: match it in time linear in its size, with no backtracking; count the work as it's done, since macOS's `fnmatch` takes 1.6–4.5 ns per pair of pattern and name bytes, and leave the input out past a budget (an estimate made up front missed long parts against long names); classify the input once when it's read, so every check before a charge is constant, and keep per-kind lists so nothing is walked free; and work it off the main actor in a cancellable `@concurrent` function (`ReviewOrder.ordered`). A backtracking matcher took 4 s a file, on the main actor, for one 181-byte line of `**/` (the code review).
- Diffs are SwiftUI rows in one flattened `LazyVStack` (`DiffItem`), so review threads can sit between lines. Row backgrounds go on the row, not on the gutter text, so they cover wrapped lines.
- Syntax colors: `SyntaxHighlighter.shared` (an actor) returns tokens per `DiffLine.id`. Deleted lines are parsed with the old side, everything else with the new side. Views color the tokens with `Theme.syntax…`, and lines without tokens stay plain.
  - The grammar's query `.bundle` lives in the app's Resources, or next to the test bundle. `Bundle.main` alone doesn't find it under `swift test`.
  - A grammar compiles its query on first use, once per launch: Swift took 628 ms in a Debug build, on the actor, never on the main thread.
  - Same-node tie-breaks: a bare `@variable` yields to any other capture, then the more specific name wins, then the later pattern wins (tree-sitter's own rule). Grammars disagree on where they put their catch-all.
- Commit graph: rows have one fixed height (`GraphCell.rowHeight`) in a `LazyVStack` with no spacing, because a `List`'s row insets would break the lines between rows. Each row's `Canvas` draws its `GraphRow`.
  - The `Canvas` renderer closure isn't main-actor isolated, so statics it reads must be `nonisolated`.
- Blame is SwiftUI rows (`BlameLineRow`), like the diff, not STTextView: each line gets a gutter, a hover, and an age bar as a row background.
- Whole files of code without a gutter (a plain file view): a read-only STTextView (TextKit 2) wrapped in `NSViewRepresentable`. Switch to `NSTableView` only if a SwiftUI list measurably lags; profile with Instruments first.
- Measured 2026-12-02 (`ScrollPerformanceTests`):
  - A graph row costs about 1.2 ms to make, and a diff row about twice that. On a diff row, `.textSelection` is ~20% and attributed syntax text ~10%; most of the rest is SwiftUI text layout.
  - Every 1,000 items in a `LazyVStack` add ~1.2 ms a step.
  - Matching text against thousands of items (M8's ⌘K, 26,096 on git/git): `Character` comparisons and properties cost about 400 ns a character. Fold each character once to a number, with ASCII read directly; score every item, but find match positions only for the rows shown; and keep the best few hundred. Above about 2,000 items, rank off the main actor in a cancellable task.
  - With 20,201 graph rows after a jump (2026-12-03, Release build, two rows a step): median 8.1 ms and p95 13.3 ms near the top, median 9.4 ms and p95 23.4 ms 20,000 rows down. So a very long list drops some frames deep down.
  - Keep per-row modifiers few, and rerun the benchmark after changing a row.
  - Linked subjects (M7, 2026-12-03): on a repository where every subject has a link, a two-row step went from a median of 5.8 ms to 8.6 ms (p95 7.3 to 9.8); git/git 6.6 to 7.2. Parsing takes 46 µs a subject; the rest is laying out an `AttributedString`, and colored runs cost as much as links. So rows keep links but no popover or task.
- Accessibility of lazy stacks and attributed text (M7, 2026-12-03):
  - A lazy stack inside another, wholly out of view, reports an infinite frame, and reading the window then fails. Put several diffs' rows in one lazy stack (`DiffRows.rows`).
  - A `Text` whose links change while its words don't keeps its old links for accessibility, so give it `.id(links)`.
- Accessibility: a row that shows one thing (a commit, a diff line, a blame line) is one VoiceOver element with a spoken label. Its context-menu items become `accessibilityActions`. Icon-only buttons get `.accessibilityLabel`; `.help` is only a hint.
- A selected `List` row is filled with the accent color, and colored secondary text on it is hard to read. In an `.inset` list (macOS 26, 2026-12-04), `@Environment(\.backgroundProminence)` stayed `.standard` on the selected row, so pass `isSelected` from the list's selection and switch to `Theme.text` (`PullRequestRow`).
- A value the store changes after a view was built, such as the graph's Working changes row (BF-22): read it in the `body` of a view of its own, not in a lazy `ForEach` closure that is handed it. After a commit moved HEAD, the graph reloaded, built the row with the status from before the reload, and the closure never saw the fresh one, though the detail pane (read in a `body`) did. Seen only as "commit, then edit, then look": a leave-and-return, a visible edit alone and a first fix that moved the row into another view all looked right. A hosted `RepositoryView` with a fake git whose HEAD and status change, rendered before and after, fails without the fix (`WorkingRowLiveTests`).
- A row with a menu: put `.contentShape(.rect)` before its `.background` and `.contextMenu`. A clear background isn't hit-testable, so otherwise the menu opens only over the row's text (M8's tab rows, seen in a real run). Select on `.onTapGesture` and open on `.simultaneousGesture(TapGesture(count: 2))`.
- A row's press (VoiceOver's activate, and Computer Use's indexed click) runs its accessibility action. In a list beside a detail pane, that action selects; navigation goes in the row's menu (M8's stashes jumped away on a press).
- A detail kept by `.id(<stable ID>)` keeps its `@State` store when its item changes: pass what can change (a stash's `stash@{n}`) as a `let`. An offscreen `NSHostingView` under `swift test` has no accessibility children, so check such identity in a real run.
- Wrapping text (`.fixedSize(horizontal: false, vertical: true)`) outside a `ScrollView` counts toward the window's minimum height at the narrowest width, where it wraps every few characters. M8's comparison summary made the content 25,420 pt tall, off the screen. Put such text in a `ScrollView`, sized to its content up to a cap (`ComparisonSummary`), and check `NSHostingController(rootView:).sizeThatFits(in: .zero)` in a test. A short note just needs `.lineLimit(n)` without the fixed size: M9's "Since my review" note made the content 1,353 pt tall before (`SinceReviewBar`).
- A `List` given a selection in the same update that inserts that row draws the row twice and shifts the rows below (BF-21: the restored sidebar selection, while the account groups replaced the loading row). Apply such a selection once the rows settle: the binding hides it until `settledRows`, set from a `Task` in `onChange(initial: true)`, equals the rows.
- `NavigationSplitView` keeps a sidebar the user widened, so the window's minimum width must fit the sidebar at its widest (BF-05).
- Tooltips: the app registers `NSInitialToolTipDelay` = 500 ms (BF-08). A segmented `Picker` has no per-segment help: use `NSSegmentedControl.setToolTip(_:forSegment:)`. `.help` on a container overrides its buttons' help. `addToolTip` doesn't retain its owner: pass a static `NSString`.
- Pass actions through the environment as `Equatable` structs whose `==` compares only their data (`PaneControls`), so a new closure doesn't redraw every reader. `Pill` truncates in the middle: `.fixedSize()` a status chip that must stay whole. `chartXScale(domain:)` doesn't clip marks: plot only what's in the span (Timeline).
- GitHub markdown: render the API's `bodyHTML` in a SwiftUI `WebView` with JavaScript disabled, and open links in the default browser.
- Opening a file at a line in an editor (`Editors.swift`, M8): VS Code and Cursor through their bundled CLI, `<app>/Contents/Resources/app/bin/code --goto <file>:<line>`. A `vscode://file` link makes VS Code ask first (`security.promptForLocalFileProtocolHandling`, on by default), and when VS Code isn't in front, that alert can sit unseen and hold up every later open, its CLI's included (VS Code 1.149, 2026-12-04). Run `xed` with `DEVELOPER_DIR=<the Xcode>/Contents/Developer`.

## Design (CR-01: Claude-style content on Liquid Glass)

- Full spec: `.agents/plans/change-request/cr-01-claude-liquid-glass-design.md`.
- Layers: navigation (sidebar, toolbar, menu bar, sheets) is system Liquid Glass, so don't override its backgrounds. Content uses `Theme` (`canvas`, `surface`, `border`, `text…`, `accent`), so views never use raw hex values or system grays. Views drawn by AppKit (the diff's `DiffTextView`) use the same tokens as `NSColor`s from `Palette`, which `Theme` reads from.
  - The content column runs under the glass sidebar and toolbar, and `.background(_ style:)` fills the safe area by default. A background at the column's edge therefore spreads under them; pass `ignoresSafeAreaEdges: []` (CR-10's pane rail was 305 pt wide in the accessibility tree before that).
- Diff text: each run of up to 250 lines between threads is one read-only TextKit 1 `NSTextView` (`DiffSegmentView`), so selection spans lines and a copy holds only code. Gutters and tints are drawn in `drawBackground(in:)`, under the text and its selection; drawing after `super.draw` didn't show. Inside a loop, set a fill color for every rect you fill: an optional `setFill()` that's skipped leaves the previous color, black at first.
- Type: New York serif (`design: .serif`) for headings and detail titles, SF Pro for UI text, SF Mono for code, SHAs and paths.
- Controls:
  - One primary action per view: `.buttonStyle(.glassProminent)` with `.tint(Theme.accentStrong)`; secondary actions use `.glass`.
  - Status is a `Pill` (a capsule at about 14 % tint).
  - A fix the user must run is shown as a `CommandChip`.
- Respect `accessibilityReduceTransparency` (solid `surface` instead of glass). Snapshot every new view in light and dark.

## Logging, errors, privacy

- Log with `Logger(subsystem: "io.github.quangdvn.AnotherGitUI", category: "<Module>")`. Interpolated values default to `privacy: .private`. Never log tokens or `Authorization` headers.
- Give each module one typed error enum conforming to `Error` and `LocalizedError`. UI messages say what to do: which command to run or which button to press.
