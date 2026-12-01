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
2. [ ] Global hotkey to show or hide the window, configurable by the user. If a package is needed, use sindresorhus/KeyboardShortcuts pinned `exact:`, after user approval.
3. [ ] App Intents and App Shortcuts: "Open pull request" and "Show review requests" (Spotlight and Shortcuts).
4. [ ] Deep links: URL scheme `another-git-ui://` (`/pr/<owner>/<repo>/<n>`, `/repo?path=<path>`) handled with `onOpenURL`.
5. [ ] AI summaries with Foundation Models: "Explain this PR / commit" from the diff and description.
   - Check `SystemLanguageModel.default.availability`.
   - On-device by default; server models only with an explicit opt-in.
   - For long diffs, summarize per file and then combine.
   → verify: unit tests with a fake model protocol; a real run on a sample PR
6. [ ] GHES and GHE.com hosts: endpoints as in skill `github-api`; accounts still come from gh.
7. [ ] Performance and accessibility pass:
   - Instruments (Time Profiler, Allocations) on the inbox, graph and diff views.
   - VoiceOver labels.
