# CR-16: reopen where you left off

Asked by the owner on 2026-12-03: "How about we keep the session from last open. For example, I am checking the git branches of one repo, close the app, then when I re-open, I get back to the default `Review requests`". Status: done 2026-12-03 (`feat/reopen-where-you-left-off`).

## Problem

- The app always opens on Review requests. Where the window is (`Navigation`) lives only in memory.
- macOS's own window restoration doesn't bring it back. It only runs when "Close windows when quitting an application" is off in System Settings, and that setting is on by default.

## Change

- The app saves its place each time it changes, and opens there next time, from the first frame:
  - **an inbox section**, with the pull request selected in each section;
  - **a linked repository**, opening as it does when picked in the sidebar, at its newest commits. If it's no longer linked, the app opens on Review requests.
- **Not saved:** Setup, and a pull request opened from a link. Both need gh's answer before they can show anything, so the app opens on the place before them.
- **A link or a folder that opens the app** still wins: the app goes where it points.
- **Already kept:**
  - by macOS: the window's size and position, and the sidebar's width and visibility;
  - by the app: a closed pane (CR-10), folded groups (CR-05), and the account shown.
- **Left out:** the commit selected in a repository, the scroll position, and a pull request's tab. Each page would have to save its own state. Later, if wanted.

## Steps

1. [x] AppState: `Navigation` saves the place and each section's pull request in the defaults. The model restores them at launch, before the window shows. A repository is restored only if it's still linked.

→ verify:
- Tests:
  - an inbox section with its selected pull request, and a repository, are saved and restored;
  - a repository that's no longer linked falls back to Review requests;
  - Setup and a pull request opened from a link leave the saved place as it was.
- A real run: pick a repository, quit, and open the app again: it opens on that repository. Then the same with an inbox section and a pull request selected in it.

- Evidence:
  - Tests (`NavigationTests`):
    - an inbox section and each section's pull request come back;
    - a repository comes back through a new `AppModel`, but not once it's no longer linked;
    - Setup and a linked pull request leave the saved place as it was.
  - A real run of an installed build with this change (a local build that also had BF-18 and CR-17), 2026-12-03, through Computer Use:
    - **A repository.** With this repository picked in the sidebar, the defaults held `place = repository:<its path>`. After ⌘Q, the reopened app's first frame was on the repository.
    - **An inbox section.** With My pull requests and its first pull request (#40) picked, the defaults held `place = inbox:authored` and the section's pull request ID. After ⌘Q, the app reopened on My pull requests with #40 selected and its detail open.
  - Computer Use couldn't pick sidebar rows by clicking while the window was inactive. The arrow keys did.

## Done when

Quitting and reopening the app brings back the place you were looking at.
