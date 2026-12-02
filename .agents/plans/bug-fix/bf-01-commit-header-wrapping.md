# BF-01: commit header text breaks when the window narrows

Reported by the owner on 2026-12-02, with screenshots. Status: fixed 2026-12-02 (`fix/commit-header-wrapping`); real-run check in the QA pass.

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

1. [x] Identifiers never wrap.
   - Ref pills, SHAs, parents and branch chips use `.lineLimit(1)` and keep their natural width.
   - A long ref name truncates in the middle (`origin/docs/…-prune`), with the full name in its help tag, and is capped at about 220 pt.
2. [x] The row reflows instead of squeezing.
   - Pills, the SHA and the parents sit in a small wrapping `FlowLayout`, so items move to the next line whole.
   - The action buttons are their own group, and it never shrinks.
3. [x] Buttons collapse cleanly. `ViewThatFits` shows "Explain" and "Open on GitHub" with their titles when they fit, otherwise icon-only buttons with help tags and accessibility labels.
4. [x] The PR detail header gets the same button treatment.

→ verify: snapshots of the header at 360, 560 and 900 pt in light and dark, with long ref names. Then a real run that narrows the window (Computer Use).
   - Done 2026-12-02:
     - `Pill` texts use `lineLimit(1)` with middle truncation.
     - `CappedWidth` caps ref pills (220 pt) and branch chips (260 pt) without stretching them; `frame(maxWidth:)` would stretch them and centre them in empty space.
     - `FlowLayout` wraps the refs, the ID group and the parents group as whole items. `AdaptiveButtons` (`ViewThatFits`) drops the button titles to icons; titles stay as help tags and accessibility labels.
     - The commit header's buttons moved to the author row, whose text truncates first. The PR header's author, branch and stats rows also flow.
   - Evidence:
     - `flowLayoutMovesWholeItemsToTheNextRow` checks 1, 2 and 3 rows and the cap.
     - Snapshots `commit-header-{360,560,900}-{light,dark}.png` and `pull-request-420-{light,dark}.png`: no word breaks, a long tag truncated mid-name, icon-only buttons at 360 pt.
     - ImageRenderer leaves out glass buttons in some renders, so the buttons are checked in the QA real run.

## Done when

At every width the window allows, no identifier breaks mid-word and no button shows a cut-off title.
