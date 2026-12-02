# BF-12: Compare's edge cases

Found in the QA run on 2026-12-02 (F5, F6, F7). Status: fixed 2026-12-03 (`fix/compare-edge-cases`).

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

1. [x] With no base or no head, Compare shows why instead of a spinner: "No commits yet", or "Only one branch, so there's nothing to compare it with yet". Compare… stays enabled, so the reason is one click away.
2. [x] Picking another base or head clears the old comparison; the summary says "Comparing…" until the new one arrives.
3. [x] After each comparison, a tab that's empty moves to the first non-empty one: ahead, then behind, then files.
4. [x] Counts are formatted the same way everywhere (`formatted()`, with grouping).
5. [x] GitEngine: a comparison comes in two stages.
   - First the counts, the commit lists and the merge base; they show at once.
   - Then the files, with `--numstat` counts.
   - The Files tab shows a spinner until they arrive.
6. [x] F7: when the patch is too large, files keep their `--numstat` counts and say "Diff too large to show". Binary files (numstat `-`) keep "Binary file".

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

- Evidence:
  - `CompareTests` (real repositories): the first stage has the counts, lists and merge base and no files; the files come from `changes(from:to:)`; past the patch limit files keep their `--numstat` counts and only the binary one is binary.
  - `CompareStoreTests` (a scripted git that holds commands back): both empty states; the counts land before the files; a newer choice cancels the comparison before it, whose files never land; choosing a ref clears the old comparison; the tab rule.
  - `compareSummaryGroupsItsCounts`, and light and dark snapshots with "Comparing…", "Binary file." and the empty note.
  - A real run of the installed build (Computer Use), 2026-12-03:
    - a repository with no commits: Compare says "No commits yet", with no spinner;
    - a large public clone (8,122 commits), a release tag 6,706 commits behind as the base:
      - the sentence says "6,706 commits ahead of and 1 behind", as the tabs do;
      - the first stage took 67–99 ms, and the 7,090 files followed in 2.0 s (the QA run waited 6.7 s for everything);
      - the Files tab said "Files" with a spinner until they came;
      - every file kept its counts (7,090 files, +1,057,003 −631,053 in all) and said "Diff too large to show.";
    - the tab rule: 0 ahead and 222 behind moved the view from Ahead to Behind, and a base with 1 behind kept it there.
  - Found in the run and fixed: long ref names wrapped the header's title as "Compar" / "e". The title keeps its size, the pickers shorten long names in the middle, and their help names the full ref. Rechecked: one line.
  - The first timing in the run, 14 s for the files, was my own deep accessibility query holding the main thread. The same call in-process took 1.0 s, and the run above took 2.0 s.

## Done when

Compare always says what it found or why it can't, and a large range shows its counts at once.
