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
| `GitHubAPI` | transport, REST/GraphQL requests, models, ETag store, rate limits | — |
| `GitEngine` | git commands and parsers | `Shell` |
| `AppState` | `@Observable` stores, use cases, on-disk cache | `GHAuth`, `GitHubAPI`, `GitEngine` |
| `AppUI` | SwiftUI views and AppKit bridges | `AppState` |

- The app target (`App/`) holds only `@main`, the scenes, the composition root (where the real implementations are built), assets, Info.plist and entitlements.
- Dependencies point downward only. Only `AppUI` and the app target import SwiftUI or AppKit.

## Concurrency and state

- Swift 6 language mode with complete strict concurrency, and zero warnings.
- UI state lives in `@Observable @MainActor final class …Store`. The owning view holds the store in `@State`; children receive it through init or `@Environment`.
- Services are `actor`s or `Sendable` structs. Models are `Sendable` value types, and `Codable` when they cross the API or cache boundary.
- Load view data with `.task(id:)`, which cancels automatically, and pass cancellation on to requests and child processes.
- Don't use `Task.detached`, GCD or Combine in new code unless an Apple API requires it.

## Testability

- Put every side effect behind a protocol injected at the composition root: `CommandRunner`, `HTTPTransport`, `Clock`, `FileStore`.
- Unit tests use fakes and recorded fixtures, with no network, gh or git. Live smoke tests are opt-in through `AGUI_LIVE=1`.
- Use Swift Testing (`import Testing`, `@Test`, `#expect`, `#require`). Write parameterized tests for parsers.

## UI

- Layout: `NavigationSplitView` with a sidebar (Inbox sections, Repositories), a content list, and a detail pane (PR or commit). Use system materials and SF Symbols.
- Keyboard first: every primary action is a menu command (`.commands`) with a shortcut.
- Large data:
  - Use `List`/`LazyVStack` with stable ids and no `AnyView`.
  - Build display strings and diff layouts off the main actor.
  - Page or stream; never load everything up front.
- Code and diff text: a read-only STTextView (TextKit 2) wrapped in `NSViewRepresentable`. Switch to `NSTableView` only if a SwiftUI list measurably lags; profile with Instruments first.
- GitHub markdown: render the API's `bodyHTML` in a SwiftUI `WebView` with JavaScript disabled, and open links in the default browser.

## Logging, errors, privacy

- Log with `Logger(subsystem: "io.github.quangdvn.AnotherGitUI", category: "<Module>")`. Interpolated values default to `privacy: .private`. Never log tokens or `Authorization` headers.
- Give each module one typed error enum conforming to `Error` and `LocalizedError`. UI messages say what to do: which command to run or which button to press.
