# CR-18: a walkthrough that covers 0.2.0

Asked by the owner on 2026-12-03, before tagging 0.2.0: "for 0.2.0 release, do you think the current walkthrough cover enough of the app features?". Status: done 2026-12-03 (`feat/walkthrough-0-2`).

## Answer

It covers the core: accounts, the inbox, reviewing, local history, ⌘K, pins and the global hotkey. It was written before most of 0.2.0, though, and leaves out:

- switching branches from a repository's header, and the branch's pull request (CR-09, CR-13);
- closing a pane to give the other the whole width (CR-10);
- dragging a repository to another account (CR-07);
- Explain, the summaries written on the Mac, which 0.1.0 already had.

The rest of 0.2.0 needs no teaching: the icon, profile pictures, reopening where you left off, sooner tooltips, light or dark.

Also, the walkthrough is at version 1. Anyone who has seen it won't be shown it again after updating.

## Change

- **The same six pages, each still one or two sentences**, with the missing workflows folded in:
  - **Your gh accounts:** dragging a repository to another account changes its account.
  - **Review without the browser:** Explain sums a pull request up on this Mac.
  - **Your local history:** a repository's header switches branches, and opens the branch's pull request or starts one.
  - **Getting around:** closing a pane gives the other the whole width (⌥⌘1, ⌥⌘2). The folding line goes, since folding needs no teaching.
- **Version 2:** existing users see the walkthrough once more after updating; new users see it once, as before. Replaying it from the App menu or Help is unchanged.
- **Left out:** a separate "What's new" page. The refreshed pages serve new and existing users alike, and the release notes list everything.

## Steps

1. [x] AppUI: the four pages' text.
   - Amended while implementing:
     - the accounts page had three sentences, so it now has two;
     - the history page's second sentence is "Its header switches branches, and opens or starts their pull requests.", which keeps it to three lines without a word left alone on the last.
2. [x] AppState: `walkthroughVersion` is 2.

→ verify:
- Every page's snapshot, in light and dark: the text fits, at most two sentences each.
- `WalkthroughTests` still pass: shown once per version, after Setup.
- A real run of the installed build: the walkthrough opens once on launch, since its saved version is 1, and not again on the next launch.

- Evidence:
  - `walkthroughPagesRenderInLightAndDark`: all twelve snapshots fit, at most four lines of text per page.
  - `WalkthroughTests` pass.
  - A real run of the installed Release build (0.2.0, with this change), 2026-12-03, through Computer Use:
    - with the saved version at 1, the walkthrough opened at launch;
    - Next showed pages 2 to 6 with the new text;
    - Get Started saved version 2;
    - after ⌘Q and a relaunch, Setup passed at 0.7 s, and no walkthrough opened in the next ten seconds.

## Done when

Someone who opens 0.2.0 for the first time, or after 0.1.0, meets every workflow they can't easily find by looking.
