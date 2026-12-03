# M8: find and browse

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
   - Amended after measuring (2026-12-03, git/git: 86,479 commits, a commit-graph with Bloom filters, Apple Git 2.54):
     - **Flags:**
       - Plain words and `message:` become `--grep`, as literal text in any case (`--fixed-strings -i`); several must all match (`--all-match`).
       - `author:` becomes `--author` with `--use-mailmap`, so a person's old addresses count. For git/git's maintainer it matched 28,872 commits across five addresses, where `shortlog` counts 28,876.
       - `file:` becomes a `:(literal)` pathspec, or `:(glob)` when it has `*`, `?` or `[`. `:(literal)` keeps the Bloom filters' speed.
       - `after:` and `before:` become `--since` and `--until`.
       - `change:text` becomes `-S`, and `change:/regex/` becomes `-G`, with `--no-textconv`.
       - Qualifiers combine with AND; `--author` with `--grep` already does.
     - **Results** come in git's date order, not `--topo-order`. They look like the graph's rows without its lanes, which mean nothing in a filtered list, with the commit detail beside them. A search stops at 1,000 commits, and then says so and asks for a narrower one.
     - **Timings:**
       - Message, author and a date range: the first result in about 40 ms, the whole walk in about 1 s.
       - A file: 145 ms in all, or 513 ms without Bloom filters. A folder (`builtin/`) takes 0.9 s, and a glob with a fixed start 0.36 s. A glob starting with `**/` takes 4–13 s, with the first result within 0.25 s.
       - `-S` walks the whole history in 17.6 s, and its first match came after 1.7–1.9 s; `-G` takes 36 s. Git's pickaxe uses one core.
     - **So `change:` runs in 8 windows of commit dates at once** (`--max-age`/`--min-age`). `-S` then takes 2.9 s, with the first match in 0.65 s. Each window's results show in date order as they come.
       - The windows' bounds come from `rev-list --timestamp` (0.6 s). They're read once per repository while the app runs, when the search field first opens; stale bounds still cover every commit.
   → verify: GitEngine tests per qualifier and for their combinations; on git/git, the first results within 1 s with a commit-graph; a real run
2. [ ] ⌘K speaks git, read-only. In a repository, the palette also finds branches, tags, commits (by SHA or subject), files (opening their history) and git views ("Jump to HEAD", "Search history…").
   - Tighter fuzzy matching (QA F24), so loose matches don't crowd out close ones.
   - Amended (2026-12-03):
     - **F24's example:** "ice" matched letters scattered across "Link a local clone" and "gh's active account".
     - **The rule:** a word matches as one run anywhere. Otherwise it starts a word, and each jump to a later word lands on that word's start: after a space or punctuation, a capital in camelCase, or a digit after letters. Letters can still be skipped inside a word, so "setings" finds Settings.
     - **What it reads, on git/git:** 4,876 files (`ls-files -z`, 53 ms), 1,020 tags (76 ms) and the branches, read when the palette opens in a repository. Commits are the loaded rows' subjects; a hex query of 4 or more characters also asks git for that commit.
     - Ranking that many items is measured per keystroke, and moves off the main actor if it takes more than a few milliseconds.
   → verify: `FuzzyText` tests with the QA run's examples; palette tests per kind; a real run
3. [ ] Repository tabs (overview decision 3). A repository's page gets tabs: History (today's graph), Branches, Tags, Stashes, Worktrees, Contributors.
   - **Branches:** local and remote, each with its upstream, ahead/behind (M7), last commit and PR state. The PR states come from CR-13's batched lookup (one query covers 50 branches for 1 point). Selecting one focuses the graph on it (M7 step 3), and Explain works on its changes against its base.
   - **Tags:** name, date, message for annotated tags, and the GitHub release when there is one.
   - **Stashes:** the list, and each one's diff including untracked files (`git stash show -p --include-untracked`). Explain works on it. Applying, popping and dropping are M14's.
   - **Worktrees:** every worktree of the repository (`git worktree list --porcelain`), not only the app's own; M12 adds their state.
   - **Contributors:** commits per person (`git shortlog -sne`), with CR-17's profile pictures and a filter to their commits.

   Each tab loads only when opened.
   - Amended after measuring (2026-12-03, git/git). First loads: Branches 56 ms, Tags 76 ms (1,020 tags with their messages), Worktrees 47 ms, Stashes 49 ms, Contributors 0.9 s (2,541 people).
     - **Branches:** one `for-each-ref` gives each branch's upstream, ahead/behind (`LC_ALL=C`), the worktree it's checked out in (`%(worktreepath)`), and its last commit's date, author and subject. The pull request states are looked up for the rows in view.
     - **Tags:** a tag's GitHub release comes from `release(tagName:)`, 50 aliases a query for 1 point, null when there's none. Checked live on this repository. Only the rows in view are looked up.
     - **Stashes:**
       - The list is `stash list -z --format=…`, which prints nothing and exits 0 when there are none.
       - A stash's diff is the commit-changes recipe against its first parent, plus its third parent's files (the untracked ones) as a root commit.
       - `stash show -p --include-untracked` isn't used: it ignored `--src-prefix` and `--dst-prefix`, and printed bare paths.
     - **Contributors:**
       - `log --use-mailmap -z --format=%H%x00%aN%x00%aE%x00%at HEAD`, counted in the app. It takes as long as `shortlog -sne`, which prints prose, and it gives each person's newest commit.
       - The filter is step 1's `author:` on their mapped email.
       - Their pictures use CR-17's lookup with that newest commit. It's batched with aliases, 50 a query, for the rows in view.
   → verify: GitEngine fixtures per tab; snapshots, light and dark; on git/git, each tab's first load measured and logged
4. [ ] Branch clean-up. Local branches whose PR was merged (by squash, rebase or merge) or closed are listed, using PR state rather than git ancestry.
   - One action deletes them, after a confirmation that lists them.
   - It never deletes the current branch, a branch checked out in a worktree, or one with commits its PR doesn't have.
   - A deleted branch's SHA is shown afterwards, to restore it.
   - Amended (2026-12-03):
     - CR-13's lookup also reads each pull request's `headRefOid`, checked live.
     - **A branch is offered only when:**
       - its pull request was merged or closed, and none is open;
       - it isn't HEAD's branch, and isn't checked out in a worktree (`%(worktreepath)`);
       - its tip is the pull request's last commit, or an ancestor of it (`merge-base --is-ancestor`). That needs the last commit in the clone; without it, the branch is listed as kept, with the reason.
     - **Deleting** is `git branch -D <names>`: `-d` refuses a squash-merged branch, since its commits aren't in the base. The confirmation shows the command.
     - Afterwards each branch's SHA shows, with `git branch <name> <sha>` to restore it.
   → verify: a fixture with fake PR data, covering each refusal; a real run on this repo's squash-merged branches
5. [ ] Release notes for a range, such as the last tag to HEAD. Commits are grouped by Conventional Commit type, with their PR links and authors, ready to copy as Markdown. An on-device summary paragraph is optional. Nothing is published.
   → verify: tests with a fixture history; a real run comparing this repo's v0.1.0 and v0.2.0
6. [ ] Links with editors.
   - **Editor → app:** `another-git-ui://blame?path=<file>&line=<n>` and `…/history?path=<file>&line=<n>` open the file's blame or line history in its linked repository. A folder that isn't linked asks first, as `repo` links do.
   - Settings ▸ Editors shows ready-made snippets: a VS Code task (`${file}`, `${lineNumber}`) and a JetBrains External Tool (`$FilePath$`, `$LineNumber$`). Xcode isn't covered, since it can't pass the file and line.
   - **App → editor:** "Open in <editor>" at the line, from blame, history and diffs. It extends the `Editor` helper, which opens folders only today, using each editor's documented file-and-line form, such as `vscode://file/<path>:<line>`.
   - Amended (2026-12-03):
     - **Links put `path` last:** `another-git-ui://blame?line=<n>&path=<file>`. The app takes everything after `path=` as the path, so `&` and `#` in a name survive.
     - `/usr/bin/open` percent-encodes spaces and non-ASCII characters itself (checked on macOS 27.2), so a snippet passes the editor's path as it is.
     - **The editors' forms:**
       - VS Code: `vscode://file/<path>:<line>:<column>` (its command-line docs); Cursor, a fork of it, uses `cursor://`.
       - Zed: `zed://file/<path>:<line>`.
       - JetBrains IDEs: `<ide>://open?file=<path>&line=<n>`, such as `idea://` (JetBrains support).
       - Xcode: `xed --line <n> <path>`.
       - Sublime Text: its bundled `subl <path>:<line>`.
     - Settings ▸ Editors also chooses the editor, among those installed. This Mac has VS Code, Cursor, Zed, Xcode and IntelliJ IDEA.
   → verify: `DeepLink` tests, including a path with spaces and non-ASCII characters; a real run from VS Code's task, and back into VS Code at the line
7. [ ] (Could) Timeline: a chart of a file's or the repository's commits over time, with one row per author. A dot's size is the change's size, and selecting a dot opens the commit. It's drawn with Swift Charts.
   - Amended after measuring (2026-12-03, git/git):
     - Sizes for the whole history take 36 s (`log --numstat`).
     - A file's whole history with sizes takes 1.4 s (`builtin/log.c`, with `--follow`), and the repository's newest 2,000 commits 1.2 s.
     - So the repository chart shows the newest 2,000 commits; a file's shows its whole history.
   → verify: snapshot, light and dark; on git/git, the repository chart measured

## Done when

- A content search over a big repository returns its first results within a second.
- Branches, tags, stashes, worktrees and contributors each take one click to see.
- Merged branches can be cleaned up safely in one step.
- An editor can open the app at the line being read, and the app can send it back.

## Open questions

- Is the Timeline worth building in this roll-out? Answered 2026-12-03: yes, last, and kept to what's cheap to read (step 7).
