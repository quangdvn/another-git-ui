# BF-02: diff text selection stops at one line and looks wrong

Reported by the owner on 2026-12-02, with a screenshot. Status: fixed 2026-12-02 (`feat/diff-text-view`, with CR-02); real-run check in the QA pass. The new look of the rows is [CR-02](../change-request/cr-02-diff-readability.md).

## Symptom

- Dragging across diff lines only selects inside the line where the drag began. There's no way to select and copy several lines.
- The selection is a heavy orange block (the app's accent) on top of the green or red row tint. It reads like an error mark, not a selection, and it covers only the glyphs, not the row.

## Cause

- Each diff line is its own SwiftUI `Text` with `.textSelection(.enabled)` (`DiffText` in `AppUI/DiffView.swift`). SwiftUI selection never crosses from one `Text` to another.
- The highlight is the system selection color, and that follows the app's `AccentColor`.

## Approach

Draw each run of diff lines with one AppKit text view, the way native diff tools do.

- **Segments.** A `DiffSegment` is a run of lines from one hunk: it ends at the next inline thread or comment composer, and holds at most 500 lines. `DiffItem.make` emits segments instead of single lines. Threads and composers stay SwiftUI rows between segments, so the lazy stack still virtualizes.
- **Text view.** A read-only `NSTextView` (TextKit 1, selectable, no scroller of its own) holds only the code. Line numbers and `+`/`−` aren't in its text, so ⌘C copies clean code. Its height comes from `sizeThatFits`.
- **Gutter and row tints.** The same view draws the gutter (old and new line numbers, then the marker) and the full-width row tints, at each row's position. Neither can be selected.
- **Selection color.** Selection uses a calm, translucent blue (`Theme.diffSelection`), as GitHub does, so it stays visible over green, red and plain rows. A selected line break extends the highlight to the edge of the row.
- **Split layout.** One text view per side. Row heights are equalized with paragraph spacing, so wrapped lines stay side by side. As on GitHub, a selection stays on the side where it began.

## Steps

1. [x] `DiffSegment` and segment building in `DiffItem.make`: threads and composers still follow their line. Update `DiffThreadPlacementTests`.
2. [x] `DiffTextView` and its representable: code-only text, syntax colors, tab stops (no space replacement, so token offsets stay valid), gutter, row tints, the no-newline mark and `diffSelection`.
3. [x] Keep what line rows had:
   - the hover `+` comment button in the gutter;
   - the context menu: Comment on Line, Show History of This Line, Copy;
   - VoiceOver lines ("Added line 13: …") as accessibility children with a "Comment on this line" action.
4. [x] Split layout with equalized row heights.

→ verify:
- A text-view test that selects across 3 rows and copies exactly their code.
- Light and dark snapshots, unified and split.
- `ScrollPerformanceTests`: the diff still scrolls within a frame.
- A real run (Computer Use): drag across lines and press ⌘C.
- Done 2026-12-02:
  - `DiffItem.segment` replaces the per-line items. A segment is at most 250 rows and ends at each thread or composer.
  - `DiffSegmentView` holds one `DiffTextView` (TextKit 1), or two in the split layout, behind a 1 pt divider.
  - The view draws the row tints, the gutter, the hover `+`, the no-newline mark and the VoiceOver line elements. A click on a line number selects that line; Shift-click extends the selection.
  - The context menu has Copy, Comment on Line N and Show History of This Line.
  - `LineNumber` and `DiffText.styled` stay for blame.
- Evidence:
  - `DiffTextViewTests`: selecting rows 1–3 copies exactly `one\ntwo\nTWO\n`. A wrapped split row gives both halves the same row heights and positions. VoiceOver children read "Added line 2: TWO".
  - `DiffThreadPlacementTests`: segments break at threads (3 segments with 2 threads, 1 without).
  - `diff-{unified,split}-{light,dark}.png` are rendered through a real window (`Snapshot.writeHosted`; ImageRenderer can't draw AppKit views).
  - Scrolling this repository's M4 diff (3,907 lines, Debug) took 12.3 ms median, 22.3–22.6 ms p95, within the 25 ms budget.

## Done when

- Dragging, Shift-clicking and ⌘A in a hunk select across lines.
- ⌘C copies only the code.
- In light and dark, the selection clearly reads as a selection on added, removed and unchanged rows.
