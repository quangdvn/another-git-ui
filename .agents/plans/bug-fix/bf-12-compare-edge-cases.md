# BF-12: Compare's edge cases

Found in the QA run on 2026-12-02 (F5, F6, F7). Status: open.

## Symptom and cause

- **F5. A repository with no commits spins forever.**
  - An unborn branch isn't a ref, so `CompareStore.load()` finds no base and no head.
  - `compare()` then returns without setting a comparison or an error, and the view shows a spinner while both are nil.
  - A repository with only one branch and no other ref ends up the same way.
- **F6. A large range.**
  - **Stale numbers.** Picking another base keeps the old comparison until the new one arrives. For seconds the old numbers show under the new ref's name.
  - **Wrong tab.** The tab is never reset. A tab that's empty for the new comparison stays selected, so the list looks empty although the branch is 3,609 commits ahead.
  - **Formatting.** The sentence builds its counts as a plain `String` ("3609 commits"), while the tabs are localized `Text` ("3,609 ahead").
  - **Speed.** `Git.compare` returns only after the merge-base patch for every file. For 7,059 files that's most of the 6.7 s; the counts take 0.15 s.
- **F7. A diff too large to show.**
  - `changes()` keeps the files without their hunks.
  - `PullRequestFile(changed:)` counts additions and deletions from the hunks, so every file shows +0 −0.
  - A file without hunks is labelled "Binary file, or a diff too large to show", text files included.

## Steps

1. [ ] With no base or no head, Compare shows why instead of a spinner: "No commits yet", or "Only one branch, so there's nothing to compare it with yet". Compare… stays enabled, so the reason is one click away.
2. [ ] Picking another base or head clears the old comparison; the summary says "Comparing…" until the new one arrives.
3. [ ] After each comparison, a tab that's empty moves to the first non-empty one: ahead, then behind, then files.
4. [ ] Counts are formatted the same way everywhere (`formatted()`, with grouping).
5. [ ] GitEngine: a comparison comes in two stages.
   - First the counts, the commit lists and the merge base; they show at once.
   - Then the files, with `--numstat` counts.
   - The Files tab shows a spinner until they arrive.
6. [ ] F7: when the patch is too large, files keep their `--numstat` counts and say "Diff too large to show". Binary files (numstat `-`) keep "Binary file".

→ verify:
- Tests:
  - an unborn repository and a one-branch repository give the empty state, not a spinner;
  - picking a ref clears the old comparison;
  - the tab rule;
  - a patch past the limit keeps each file's counts and isn't called binary;
  - the counts come back before the files.
- A real run:
  - on a repository with no commits: the message, no spinner;
  - on a large repository, a tag thousands of commits behind: the counts and lists show in well under a second, the files follow, and the numbers match in the sentence and the tabs.

## Done when

Compare always says what it found or why it can't, and a large range shows its counts at once.
