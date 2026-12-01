# M4: power features

Goal: make the app fast, keyboard-driven and integrated with the system. Use one branch per feature (`feat/<topic>`) and one PR each, as quangdvn.

## Steps

1. [ ] ⌘K command palette: fuzzy search across inbox PRs, repos and commands, with recent items.
   → verify: store tests for ranking; real run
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
