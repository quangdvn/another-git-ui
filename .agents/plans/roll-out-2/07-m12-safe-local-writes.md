# M12: safe local writes (DRAFT, needs the owner's go-ahead)

Goal: the few everyday git writes people open a GUI for, each explicit and undoable: stage hunks or lines, commit or amend, stash, switch or create a branch, fetch, pull and push. This changes the app from mostly read-only to a git client, so it ships only if the owner says yes (overview, open question 1).
Branches: `feat/staging`, `feat/commit`, `feat/branches-and-remotes`, `feat/undo-journal`. Skills: `git-cli`, `swift-app-conventions`.

## Why now

- **Demand.** Line staging is the most-requested missing feature in editors' git panels (Zed #45295: 162 👍; r/git: "I prefer a gui for … stage/commit only partial changes"). GitHub Desktop's graph and commit search have been requested for years.
- **Undo is what people love.** Tower ⌘Z, Retcon, GitUp, jj and GitButler all have it. Nori and Ramo market 30-day undo journals, and Commit+ (AGPL, SwiftUI) puts undo for staging, commits, stashes and branches front and centre ([site](https://commitplus.app/)).
- **Cheap rivals.** Fork costs $59.99, Nori is free and Ramo €34, so parity alone won't win. Being safe, with an undo for everything, will.

## Rules

- Every write runs only after a click, as `git -C <path>` with machine-readable output (skill `git-cli`).
- Before any write, the journal records what's needed to undo it: refs, HEAD and the index tree.
- No rebase UI, no conflict resolver, no force push in this milestone (the overview's "won't build").

## Steps

1. [ ] Working copy view: staged and unstaged files with diffs (reusing the BF-02 text view). Stage or unstage a file, a hunk, or selected lines (`git apply --cached` with a built patch).
   - It's where uncommitted changes first show at all (QA F17).
   → verify: GitEngine fixture tests for partial-hunk patches, including no-newline-at-end and CRLF; real run
2. [ ] Commit and amend: message editor (subject length hint, Conventional Commits prefix menu); amend only for unpushed commits unless confirmed; optional on-device commit message suggestion from the staged diff.
   → verify: fixture tests; real run
3. [ ] Branches and remotes: switch (shipped in roll-out 1 as CR-09, refusing a dirty tree; this adds stashing on request), create from any commit, fetch with progress, pull (fast-forward only by default), push with upstream. Tags read-only.
   → verify: fixture tests with a local bare remote
4. [ ] Undo journal: ⌘Z undoes the last write (reset the index, restore a ref, drop a stash entry it created). A History ▸ Undo list keeps 30 days.
   → verify: tests that each write's undo restores the exact prior refs and index; real run

## Done when

The owner can do a day's commits in the app (partial staging, commit, push) and undo any of those steps with ⌘Z.

## Open questions

- Go or no-go for this milestone in roll-out 2?
- Should commit signing (GPG or SSH) be supported from day one if the owner's repositories require it?
