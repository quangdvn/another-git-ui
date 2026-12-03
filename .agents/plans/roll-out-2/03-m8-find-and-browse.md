# M8: find and browse (DRAFT)

Goal: find any change with a search that speaks git, and see a repository's branches, tags, stashes, worktrees and contributors one tab away. Everything reads locally with git and stays fast on big repositories.
Branches: `feat/history-search`, `feat/palette-git`, `feat/repository-tabs`, `feat/branch-cleanup`, `feat/release-notes`, `feat/editor-links`, `feat/timeline`. Skills: `git-cli`, `swift-app-conventions`.

## Why now

- **The comparison's second gap.** GitLens searches the graph with `message:`, `author:`, `file:` and `change:`, or plain words. Its side views browse branches, remotes, tags, stashes, contributors and worktrees ([README](https://github.com/gitkraken/vscode-gitlens#readme), 2026-12-03).
  - The app's ⌘K finds PRs, repositories and commands only (`CommandPalette`).
  - Branches live in the header menu. Worktrees show only the app's own PR worktrees (`Worktrees.swift`). Nothing shows stashes, tags or contributors.
- **Search gaps everywhere.** GitHub Desktop has no commit search (#7022, open since 2020), JetBrains has no pickaxe (IJPL-84839), and GitKraken searches message, SHA and author only.
- **Squash merges leave stale branches** that git can't recognize as merged. Tower 17 sells PR-based "fully merged" detection in its Pro tier.
- **Editors can't reach the app.** Its links open only a PR or a repository (`DeepLink`), and "Open in <editor>" opens folders only.

## Steps

1. [ ] History search in a repository. The query takes qualifiers, and plain words search messages:
   - `message:`, `author:`, `file:` (a path or glob), `after:`, `before:`;
   - `change:` for content added or removed (`-S`, or `-G` for a regular expression).

   Each maps to `git log` flags. Results stream in pages, show in the graph's style, and are cancelled when the query changes.
   - Natural language on-device: the model turns "when did we drop the merge_commit_sha field" into qualifiers, which are shown and editable before the search runs.
   → verify: GitEngine tests per qualifier and for their combinations; on git/git, the first results within 1 s with a commit-graph; a real run
2. [ ] ⌘K speaks git, read-only. In a repository, the palette also finds branches, tags, commits (by SHA or subject), files (opening their history) and git views ("Jump to HEAD", "Search history…").
   - Tighter fuzzy matching (QA F24), so loose matches don't crowd out close ones.
   → verify: `FuzzyText` tests with the QA run's examples; palette tests per kind; a real run
3. [ ] Repository tabs (overview decision 3). A repository's page gets tabs: History (today's graph), Branches, Tags, Stashes, Worktrees, Contributors.
   - **Branches:** local and remote, each with its upstream, ahead/behind (M7), last commit and PR state. The PR states come from CR-13's batched lookup (one query covers 50 branches for 1 point). Selecting one focuses the graph on it (M7 step 3), and Explain works on its changes against its base.
   - **Tags:** name, date, message for annotated tags, and the GitHub release when there is one.
   - **Stashes:** the list, and each one's diff including untracked files (`git stash show -p --include-untracked`). Explain works on it. Applying, popping and dropping are M14's.
   - **Worktrees:** every worktree of the repository (`git worktree list --porcelain`), not only the app's own; M12 adds their state.
   - **Contributors:** commits per person (`git shortlog -sne`), with CR-17's profile pictures and a filter to their commits.

   Each tab loads only when opened.
   → verify: GitEngine fixtures per tab; snapshots, light and dark; on git/git, each tab's first load measured and logged
4. [ ] Branch clean-up. Local branches whose PR was merged (by squash, rebase or merge) or closed are listed, using PR state rather than git ancestry.
   - One action deletes them, after a confirmation that lists them.
   - It never deletes the current branch, a branch checked out in a worktree, or one with commits its PR doesn't have.
   - A deleted branch's SHA is shown afterwards, to restore it.
   → verify: a fixture with fake PR data, covering each refusal; a real run on this repo's squash-merged branches
5. [ ] Release notes for a range, such as the last tag to HEAD. Commits are grouped by Conventional Commit type, with their PR links and authors, ready to copy as Markdown. An on-device summary paragraph is optional. Nothing is published.
   → verify: tests with a fixture history; a real run comparing this repo's v0.1.0 and v0.2.0
6. [ ] Links with editors.
   - **Editor → app:** `another-git-ui://blame?path=<file>&line=<n>` and `…/history?path=<file>&line=<n>` open the file's blame or line history in its linked repository. A folder that isn't linked asks first, as `repo` links do.
   - Settings ▸ Editors shows ready-made snippets: a VS Code task (`${file}`, `${lineNumber}`) and a JetBrains External Tool (`$FilePath$`, `$LineNumber$`). Xcode isn't covered, since it can't pass the file and line.
   - **App → editor:** "Open in <editor>" at the line, from blame, history and diffs. It extends the `Editor` helper, which opens folders only today, using each editor's documented file-and-line form, such as `vscode://file/<path>:<line>`.
   → verify: `DeepLink` tests, including a path with spaces and non-ASCII characters; a real run from VS Code's task, and back into VS Code at the line
7. [ ] (Could) Timeline: a chart of a file's or the repository's commits over time, with one row per author. A dot's size is the change's size, and selecting a dot opens the commit. It's drawn with Swift Charts.
   → verify: snapshot, light and dark; on git/git, the repository chart measured

## Done when

- A content search over a big repository returns its first results within a second.
- Branches, tags, stashes, worktrees and contributors each take one click to see.
- Merged branches can be cleaned up safely in one step.
- An editor can open the app at the line being read, and the app can send it back.

## Open questions

- Tabs (recommended), a second sidebar column, or rows under each repository in the sidebar (overview decision 3)?
- Is the Timeline worth building in this roll-out?
