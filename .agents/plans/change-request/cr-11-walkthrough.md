# CR-11: a first-launch walkthrough, and a way to replay it

Requested by the owner on 2026-12-03, marked important: "We should also consider a walkthrough when user first launch the app, also there should be a place where user can replay the walkthrough", with a screenshot of the app menu. Status: done 2026-12-03 (`feat/walkthrough`).

## Change

- **When it shows.**
  - On first launch, once the window is up, a walkthrough sheet introduces the app in a few short pages.
  - It shows once per walkthrough version, so a later version can show new pages to existing users.
  - It doesn't show while gh is missing or not signed in: Setup comes first, and the walkthrough follows once Setup passes.
- **Pages**, in the CR-01 style: a serif title, one or two sentences, and an SF Symbol composition, not screenshots that go stale.
  1. **Welcome.** Your GitHub work and local history, signed in through the gh accounts you already have. Tokens stay in gh and in memory.
  2. **Accounts.** The toolbar picks the account. Repositories are grouped by the account they belong to, and gh only switches if Settings says so.
  3. **Inbox.** Review requests, your pull requests, assigned and mentions, refreshed in the background, with a notice for new review requests.
  4. **Reviewing.** Overview and Files, inline threads, a pending review, checks, merge.
  5. **History.** The commit graph, commit details, file and line history, blame, Compare.
  6. **Getting around.** ⌘K Go to…, pins and folded groups in the sidebar, and the global hotkey in Settings.
- **Controls.**
  - Back, Next and Done, and Skip on every page. The page dots can be clicked. ← and → move between pages, Return goes forward, Escape skips.
- **Replaying.**
  - App menu ▸ "Show Walkthrough…", right under "About Another Git UI", where the owner pointed.
  - Help ▸ "Another Git UI Walkthrough" too, since that's where people look for help.
- **Accessibility.** VoiceOver reads each page's title and text, the page dots are adjustable, and Reduce Motion turns the page transition into a fade.

## Steps

1. [x] AppState: `SettingsKey.walkthroughVersion` and `AppModel.walkthrough` (should it show now; done; replay).
2. [x] AppUI: `WalkthroughView` (pages, controls, keys), shown as a sheet from `RootView`.
3. [x] App: the menu items: App menu after About, and Help.

→ verify:
- Tests:
  - It shows on first launch and not after Done or Skip.
  - A new version shows again.
  - Replay shows it whatever the version.
  - It waits for Setup.
- Snapshots of each page, light and dark.
- A real run:
  - Delete the saved version, relaunch, and the walkthrough opens.
  - Skip, relaunch, and it doesn't.
  - App menu ▸ Show Walkthrough… opens it again.

- Done 2026-12-03:
  - `AppModel.isWalkthroughShown`, `walkthroughVersion` (1), `showWalkthroughIfNew()` (called by `check()`, so it waits for Setup), `showWalkthrough()`, and `finishWalkthrough()` (saves the version).
  - `WalkthroughView`: six pages, Skip, Back, Next/Get Started, clickable and adjustable dots; ←/→, Return, Escape via `onExitCommand`, and a fade.
  - App menu ▸ Show Walkthrough… after About; Help ▸ Another Git UI Walkthrough, which replaces the empty default Help item.
- Real run of the installed Release build:
  - With no saved version, the walkthrough opened at launch. The owner went through it, and version 1 was saved.
  - After a relaunch, it didn't open.
  - ⇧⌘/ opened Help, and Another Git UI Walkthrough opened it at page 1 of 6. Escape closed it.
  - The App menu item runs the same action. Computer Use can't open the app menu itself.
- Tests: `WalkthroughTests` (once per version, waits for Setup, replays) and light and dark snapshots of all six pages.

## Done when

A new user meets the app's main ideas in under a minute, and anyone can see them again from the menu.
