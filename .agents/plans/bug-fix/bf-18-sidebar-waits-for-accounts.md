# BF-18: at launch, repositories jump into their sections a few seconds late

Reported by the owner on 2026-12-03: "The left menu of list of repositories, it takes few seconds to load the accounts, while the repo display immediately, can we have a small loading time, so that when it displays, it displays all the repo in corresponding sections? You can re-open the app to witness that small timeframe". Status: fixed 2026-12-03 (`fix/sidebar-loading`).

## Cause

- The account each repository belongs to (CR-03) is worked out at every launch, and kept only in memory. Until then, the sidebar lists the repositories without sections.
- At launch the app:
  1. checks gh (`gh auth status`);
  2. refreshes the inbox;
  3. only then works the repositories out, one at a time: the remote, then, when that doesn't decide it, the accounts' SSH keys and access, which are cached requests.
- Each repository moves into its section as soon as it's worked out.
- Measured on 2026-12-03, from the window appearing, with 7 repositories and 3 accounts:
  - gh answered at 1.1 s;
  - the inbox refresh took 1.7 s;
  - the repositories took 3.3 s more;
  - so they reached their sections at 6.25 s.

## Fix

- **A loading row.** At launch, until every repository is worked out, the sidebar shows one "Loading repositories…" row with a small spinner where the repositories go, pinned ones included. Then they all appear at once, each in its section.
- **A shorter wait.**
  - The work starts as soon as gh answers, alongside the inbox refresh, instead of after it.
  - The repositories are worked out together, rather than one after another.
- **Never stuck.** The row goes away after 5 s, or as soon as gh has no account. The repositories then show as they are, and the rest move into their sections as before.
- **Only at launch.** Adding a repository or picking its account doesn't bring the row back: a new repository shows at once, below the sections, until it's worked out, as today.
- **Left out:** remembering the sections from the last launch, to show them at once. They'd be wrong whenever gh's accounts changed in between. The owner asked for the loading row.

## Steps

1. [x] AppState:
   - the model says when the repositories' sections are ready: after the first pass, when gh has no account, or after 5 s;
   - the first pass runs alongside the inbox refresh;
   - the repositories are worked out together.
2. [x] AppUI: the sidebar shows the loading row until then.
   - Amended while implementing: refreshing a single repository doesn't end the wait, even with no account yet. Adding one before gh has answered would otherwise end it early. Only the first full pass, run after gh's answer, does.

→ verify:
- Tests:
  - not ready before the first pass, ready after it;
  - ready when gh has no account;
  - ready after the time limit, while a lookup hangs;
  - the pass doesn't wait for the inbox refresh;
  - the existing account-detection tests still pass, with the repositories worked out together.
- Snapshots of the loading row, in light and dark.
- A real run: quit and reopen the app. The sidebar shows the loading row, then every repository in its section at once. The log says how long it took.

- Evidence:
  - Tests:
    - `repositoriesAreWorkedOutTogetherSharingLookups`: six repositories are inspected at the same time, with one keys request per account;
    - `theSidebarWaitsForTheFirstPassAndNotForTheInbox`: a single repository's refresh keeps the wait. The full pass ends it while the inbox's request is still held;
    - `theSidebarNeverWaitsForever`: no gh account ends the wait, and so does the time limit, with nothing worked out;
    - `sidebarLoadingRowRendersInLightAndDark`.
  - The package and its tests build with zero warnings.
  - A real run of the installed Release build, 2026-12-03 (Computer Use):
    - the first look after launch showed only the "Loading repositories" row (and Add Repository…) in the Repositories section;
    - a moment later, the pinned repository, the three accounts' sections, Other GitHub and Local only all appeared together.
  - The log, from the window appearing:
    - gh answered at 1.2 s;
    - "repositories: sections shown after 3280 ms (worked out)", at 2.9 s (it was 6.25 s);
    - that was before the inbox refresh ended, at 3.0 s.

## Done when

At launch, the sidebar shows each repository in its own section from the moment it lists them.
