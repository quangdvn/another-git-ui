# BF-01: commit header text breaks when the window narrows

Reported by the owner on 2026-12-02, with screenshots. Status: open.

## Symptom

As the detail pane narrows, the row under a commit's subject breaks text mid-word:

- Ref pills wrap inside their capsule, one syllable per line (`docs/` `in-` `stall` `-` `and` `-` `pru` `ne`). The pills turn into tall ovals.
- The SHA wraps (`c7e8d33a3af` / `e`).
- Buttons are cut short: `Expl…`, `Open o…`, or a sparkle icon followed by `…`.

## Cause

`CommitHeader` (`AppUI/CommitDetailView.swift`) puts everything in one `HStack` with no line limits:

- the ref pills, the SHA, the copy button and the parents;
- then a `Spacer`;
- then "Explain" and "Open on GitHub".

When that row is wider than the pane, SwiftUI shrinks every `Text` and lets it wrap, with hyphenation. `RefPill` (`AppUI/RepositoryView.swift`) never sets a line limit. The PR header's button row (`PullRequestDetailView`) has the same weakness.

## Steps

1. [ ] Identifiers never wrap.
   - Ref pills, SHAs, parents and branch chips use `.lineLimit(1)` and keep their natural width.
   - A long ref name truncates in the middle (`origin/docs/…-prune`), with the full name in its help tag, and is capped at about 220 pt.
2. [ ] The row reflows instead of squeezing.
   - Pills, the SHA and the parents sit in a small wrapping `FlowLayout`, so items move to the next line whole.
   - The action buttons are their own group, and it never shrinks.
3. [ ] Buttons collapse cleanly. `ViewThatFits` shows "Explain" and "Open on GitHub" with their titles when they fit, otherwise icon-only buttons with help tags and accessibility labels.
4. [ ] The PR detail header gets the same button treatment.

→ verify: snapshots of the header at 360, 560 and 900 pt in light and dark, with long ref names. Then a real run that narrows the window (Computer Use).

## Done when

At every width the window allows, no identifier breaks mid-word and no button shows a cut-off title.
