# M13: search and insight (DRAFT)

Goal: find any change quickly, see trouble before it happens, and clean up after merges. Each search runs locally with git and stays fast on large repositories.
Branches: `feat/history-search`, `feat/conflict-preview`, `feat/branch-hygiene`. Skills: `git-cli`.

## Why now

- **Search gaps everywhere.** GitHub Desktop has no commit search (#7022, open since 2020), JetBrains has no pickaxe (IJPL-84839), and GitKraken searches message, SHA and author only. GitLens added natural-language search (17.3).
- **Conflicts.** GitKraken Conflict Prevention (10.8) and GitLens 19.0's pull preview (Pro) sell early warnings. `git merge-tree --write-tree` makes them cheap locally.
- **Squash merges leave stale branches** that git can't recognize as merged. Tower 17 sells PR-based "fully merged" detection as Pro.

## Steps

1. [ ] History search in a repository: message, author, path and date (`git log` with `--grep`/`--author`/`-- path`/`--since`), and content added or removed (`-S` and `-G`, pickaxe). Results stream in pages and are cancelled when the query changes.
   - Natural language on-device: Foundation Models turns "when did we drop the merge_commit_sha field" into git flags. The flags are shown and editable.
   → verify: GitEngine tests per filter; perf on a git/git clone (first results under 1 s with commit-graph); real run
2. [ ] Conflict preview: for each open PR in a linked clone, and in Compare, `git merge-tree --write-tree` reports conflicting files before anyone merges. A warning pill in the inbox and on the PR.
   → verify: fixture with a known conflict; real run on a throwaway conflicting PR
3. [ ] Branch hygiene: local branches whose PR was merged (squash, rebase or merge) or closed, from PR state rather than git ancestry. Delete them in one action with confirmation, never deleting the current branch or unpushed work.
   → verify: fixture plus fake PR data; real run on this repo's merged feature branches
4. [ ] Navigation (QA F16, F19): the graph opens at HEAD, and jumps to a SHA, a ref or a date in a long history without paging through it.
   → verify: GitEngine tests; real run on a large clone
5. [ ] ⌘K matching (QA F24): tighter fuzzy matching, so loose matches don't crowd out close ones.
   → verify: `FuzzyText` tests with the run's examples

## Done when

A content search over a large repository returns its first results within a second. A conflicting PR is flagged before merge. Merged branches can be cleaned up safely in one step.

## Open questions

- Should conflict preview run automatically for every inbox PR in a linked clone, or only on open (CPU cost on big repositories)?
