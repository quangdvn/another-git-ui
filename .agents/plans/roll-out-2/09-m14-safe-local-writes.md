# M14: safe local writes (parked)

Parked by the owner on 2026-12-03: "let M14 stay as-is, perhaps I could change my mind, after several versions later." Nothing here is built until the owner says go.

Goal: the everyday git writes people open a GUI for, each one explicit and undoable: stage hunks or lines, commit or amend, stash, create branches and tags, cherry-pick and revert, fetch, pull and push. They're available from the working-changes row and the graph's rows. This turns the app from mostly read-only into a git client, so it ships only if the owner says yes (overview decision 2).
Branches: `docs/cr-local-writes`, `feat/undo-journal`, `feat/staging`, `feat/commit`, `feat/stash`, `feat/branches-and-tags`, `feat/cherry-pick-revert`, `feat/remotes`. Skills: `git-cli`, `swift-app-conventions`.

## Why now

- **Demand.** Line staging is the most-requested missing feature in editors' git panels (Zed #45295: 162 👍; r/git: "I prefer a gui for … stage/commit only partial changes").
- **GitLens acts from graph rows:** branch, merge, rebase, cherry-pick, revert, stash, push and pull ([README](https://github.com/gitkraken/vscode-gitlens#readme), 2026-12-03). This milestone takes the safe subset.
- **Undo is what people love.** Tower ⌘Z, Retcon, GitUp, jj and GitButler all have it. Nori and Ramo market 30-day undo journals, and Commit+ (AGPL, SwiftUI) puts undo for staging, commits, stashes and branches front and centre ([site](https://commitplus.app/)).
- **Cheap rivals.** Fork costs $59.99, Nori is free and Ramo €34, so parity alone won't win. Being safe, with an undo for everything, will.

## Rules

- Every write runs only after a click, as `git -C <path>` (skill `git-cli`), using the repository's own git config, hooks and signing.
- Before a write, the journal records what undoing it needs: refs, HEAD, the index tree, and the content of anything discarded.
- Nothing global changes: no `git config --global`, no credential helpers.
- Not in this milestone: rebase, merge, a conflict resolver, compose, or any force push.

## Steps

1. [ ] A change request records the owner's go-ahead. It overrides roll-out 1's non-goal (staging, committing and rebasing) for exactly this list, and updates the README's description of the app.
   → verify: the CR is merged before any code
2. [ ] Undo journal. Each write records its undo before it runs: refs and HEAD, the index (`git write-tree`), and the blobs of discarded changes (`git hash-object -w`). ⌘Z undoes the last write, and History ▸ Undo lists 30 days, per repository, in Application Support.
   → verify: a test per write that its undo restores the exact refs, index and files
3. [ ] Stage, unstage and discard a file, a hunk or selected lines, in the working-changes row's diff (M7 step 4). Partial staging applies a built patch with `git apply --cached`. Discarding is journaled first.
   → verify: fixture tests for partial hunks, a file without a final newline, CRLF and binary files; a real run
4. [ ] Commit and amend.
   - A message editor with a subject-length hint and a Conventional Commits prefix menu. An on-device suggestion drafts the message from the staged diff.
   - Amending is offered for unpushed commits, or for pushed ones after a warning.
   - Hooks run, and their output shows; `--no-verify` is never the default.
   → verify: fixture tests, including a failing hook; a real run
5. [ ] Stash: save (optionally with untracked files), apply, pop and drop. A dropped stash can be restored, since the journal keeps its commit (`git stash store`).
   → verify: fixture tests; a drop, then its undo
6. [ ] Branches and tags.
   - Create a branch from any commit, rename it, or delete it; a deleted branch can be restored from the journal.
   - Switching stashes and switches when asked; CR-09's switch still refuses a dirty tree by default.
   - Create a lightweight or annotated tag. Pushing it is a push (step 8).
   → verify: fixture tests; a real run
7. [ ] Cherry-pick and revert from a graph row. On a conflict, the app aborts (`--abort`), restores the tree, and lists the conflicting files; it never leaves a half-done state.
   → verify: fixture tests, with and without a conflict
8. [ ] Fetch, pull and push.
   - Fetch shows its progress. Pull is fast-forward only, and says why when it can't.
   - Push sets the upstream when needed, and never forces. It can't be undone without a force push, so its confirmation lists the commits it will send.
   → verify: fixture tests with a local bare remote; a real run against this repo on a throwaway branch

## Done when

- The owner can do a day's work in the app: stage parts of files, commit, stash, create a branch, push.
- Every step except a push undoes with ⌘Z.

## Open questions

- Go or no-go for this milestone in roll-out 2 (overview decision 2)?
- Should signed commits (GPG or SSH) be tested from day one, if the owner's repositories require them?
