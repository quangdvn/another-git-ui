# BF-17: the job log can open short of its end

Found by CI on 2026-12-03: `theJobLogWrapsAndOpensAtItsEnd` (BF-10) failed once in four runs, on the check that the log's end is in view. Status: fixed 2026-12-03 (`fix/job-log-end`).

## Symptom

- In the failed run, the log wasn't scrolled to its end when the test looked, 0.3 s after showing it.
- The other three CI runs, the real run, and ten local runs with every core busy all passed.

## Cause

Not proven: the failure hasn't been reproduced locally. The log scrolls to its end once, at its first layout, and two things can undo that later:
- TextKit 2 lays out only what's on screen and estimates the height of the rest. If the estimate grows after the scroll, the end moves past the view.
- The caret sits at the start of the text. If the text view becomes first responder, for example when its window turns key (likelier on CI, where the test process can be the active app), AppKit scrolls the caret into view: back to the top.

## Steps

1. [x] The caret starts at the end of the log, so scrolling to it keeps the end in view.
2. [x] The log follows its end until the user scrolls it, like a terminal. While it follows, a change in the text view's height scrolls it back to the end.

→ verify:
- Tests: with the text view made first responder, and with the window made narrower (more wrapping, a taller log), the end stays in view; after the user scrolls up, a resize doesn't pull the log back down.
- CI green three runs in a row.
- A real run: the log still opens at its end, and scrolling up isn't undone.

- Evidence:
  - The same CI failure happened again on 2026-12-03, on a branch without this fix (`fix/sidebar-footer-overlap`): two failures in about six runs.
  - `theJobLogKeepsItsEndUntilScrolledAway`: the end stays in view after the text view becomes first responder and after a narrower window wraps the log into more lines; after the user scrolls up, a resize leaves the log where it is. On the old code it fails: the resize leaves the log short of its end.
  - Ten local runs of the old test with every core busy didn't reproduce the CI failure, so the cause stays unproven; the new test covers the mechanism the plan names.
  - A real run of the installed build (Computer Use), 2026-12-03, on this repository's `build-and-test` job: the log opened at its end (scroll bar at exactly 1); scrolled up to 0.992, it was still there 3 s later.

## Done when

A job's log always opens at its end, and stays there until the user scrolls.
