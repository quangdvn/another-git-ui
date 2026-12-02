# BF-10: the job log opens to a blank pane

Found in the QA run on 2026-12-02 (F1): a pull request ▸ Checks ▸ Log next to a job. Status: fixed 2026-12-03 (`fix/job-log`).

## Symptom

- After a short spinner the log pane is empty, every time, for jobs with long lines.
- The accessibility tree shows a 52,538 × 39,000 pt text element. The horizontal scroller sits at 0.5 and the vertical one at 1.0, and the "2,153 earlier lines aren't shown." note is off-screen.
- The whole log is one text element of about 879,000 characters, which VoiceOver and automation can't handle.

## Cause

- `JobLogView` puts the last 3,000 lines in one `Text`, inside `ScrollView([.vertical, .horizontal])`.
- Lines don't wrap, so one long line makes the content tens of thousands of points wide.
- `.defaultScrollAnchor(.bottom)` is `UnitPoint(x: 0.5, y: 1)`: the view opens at the bottom of the middle of that width, which is empty space.

## Steps

1. [x] The log is a read-only `NSTextView` with TextKit 2, which lays out only what's on screen. It wraps lines at the pane's width, in the code font, and allows selection.
   - It opens scrolled to the end, at the left edge.
   - The "earlier lines aren't shown" note stays above the log, outside the scroll view.
   - VoiceOver reads it as a text area, line by line, as it does in an editor.

→ verify:
- A hosted test with a 60,000-character line among others:
  - the text view wraps (its content is no wider than the pane);
  - it opens with the last line visible and the left edge at x = 0.
- A real run on an Actions job with long lines: the end of the log shows at once, wrapped, and Copy still copies the whole text shown.

- Evidence:
  - Test `theJobLogWrapsAndOpensAtItsEnd`: a hosted log with a 60,000-character line wraps to the pane's width, starts at x = 0 and shows its last line.
  - A real run of the installed build (Computer Use), 2026-12-03, on this repository's `build-and-test` job:
    - the sheet opened on the log's last lines ("Terminate orphan process…"), wrapped, at the left edge;
    - "2,157 earlier lines aren't shown." sits above the log;
    - the accessibility tree has one "Job log" text area with a vertical scroll bar at 1.0 and no horizontal one;
    - Copy put the 3,000 lines shown on the clipboard, first to last.

## Done when

A job's log opens showing its last lines, readable without scrolling sideways.
