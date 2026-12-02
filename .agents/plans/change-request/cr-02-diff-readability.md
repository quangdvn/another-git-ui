# CR-02: diff colors that are easy to follow

Requested by the owner on 2026-12-02 ("the modified and deleted lines might be difficult to follow; check how Claude/Anthropic or GitHub style them"). Status: done 2026-12-02 (`feat/diff-text-view`); checked in a real run on 2026-12-03. It ships together with [BF-02](../bug-fix/bf-02-diff-text-selection.md), which redraws the same rows.

## What others do (checked 2026-12-02)

- **GitHub (Primer `diffBlob` tokens):** three strengths of the same hue.
  - The row gets a quiet tint: light `#dafbe1`/`#ffebe9`; dark green at 15%, red at 10%.
  - The line-number cells are stronger: light `#aceebb`/`#ffcecb`; dark 30%.
  - Changed words are the strongest: light `#aceebb`/`#ffcecb`; dark 40%.
  - Text keeps its normal color. A selection is a translucent blue.
- **Claude Code (terminal themes):** the same idea. A dimmed line color (dark theme: rgb(34,92,43) added, rgb(122,41,54) removed), with brighter changed words (rgb(56,166,96) and rgb(179,89,107)).
- **Ours today:**
  - The row tint (12% and 10%) is *stronger* than the gutter (10% and 8%). That's the reverse of both, so the eye finds no edge.
  - Nothing marks which words changed.

## Change

- **New tokens in `Theme`.** Each one is the palette's own `success` or `danger` at a fixed strength, so the diff stays warm (Claude) while the structure follows GitHub:

  | Token | Light | Dark |
  |---|---|---|
  | `diffAddedLine` / `diffRemovedLine` | 16% / 12% | 14% / 14% |
  | `diffAddedGutter` / `diffRemovedGutter` | 26% / 20% | 24% / 22% |
  | `diffAddedWord` / `diffRemovedWord` | 34% / 26% | 30% / 30% |
  | `diffSelection` (`info`) | 26% | 30% |

  These are the shipped values. The first draft (dark words at 42%) left syntax colors at 2.8:1, so the strengths were measured and lowered until text is at least 8:1, line numbers (in `textSecondary` on changed rows) at least 4.7:1, and syntax colors on word marks at least 3.27:1, in both appearances.

- **Word-level changes.** Within a change block (removed lines followed by added lines), the i-th removed line is paired with the i-th added line, as GitHub does.
  - Each pair is split into words, whitespace and punctuation, compared with a Myers diff, and the changed tokens get the word tint.
  - A pair that shares less than 40% of its characters isn't marked, because the row tint already says "rewritten". Lines over 1,000 UTF-16 units aren't compared.
- **Text and markers.** Code keeps its syntax colors on every tint. The `+`/`−` markers keep `success`/`danger`.
- **Hunk headers** keep the `info` tint.

## Steps

1. [x] `UnifiedDiff.wordChanges(in:)` in the Diff module returns the changed UTF-16 ranges per line ID, with tests:
   - a renamed identifier;
   - an added argument;
   - a fully rewritten line (no marks);
   - a long line (skipped);
   - unequal block sizes.
2. [x] The tokens, the drawing in BF-02's text view (row, gutter, word) and the CR-01 token table updated.

→ verify: light and dark snapshots, unified and split, showing word marks. Contrast: text stays at least 4.5:1 on the strongest tint in both appearances.
   - Done 2026-12-02:
     - `Diff/WordDiff.swift`: tokens are words, whitespace runs and single symbols. The shared prefix and suffix are matched first, then an LCS runs over the rest. Whitespace inside a changed phrase joins its marks.
     - `Theme` now reads from an AppKit `Palette` (same hex values, `Theme`'s API unchanged), which the text view draws with.
   - Evidence:
     - `UnifiedDiffTests`: a renamed identifier (`total`→`sum`), an added argument (`, c`), a rewrite (no marks), an unpartnered deletion, and a line too long to compare.
     - The snapshots show the `?` of `String?` marked, numbers in the gutter, and gutters stronger than rows.
     - A real run of the installed build (Computer Use), 2026-12-03, dark: in a commit's diff, a line changed from `1. [ ]` to `1. [x]` marks only the changed character on each side, on red and green rows with stronger gutters.

## Done when

In both appearances, added and removed rows read at a glance (gutter stronger than row), and a one-word change shows which word.
