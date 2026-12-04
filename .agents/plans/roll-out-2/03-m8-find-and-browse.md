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

1. [x] History search in a repository. The query takes qualifiers, and plain words search messages:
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
   - Amended while building it (2026-12-03):
     - **The windows' bounds:** `--since-as-filter` and `--min-age`, not `--max-age`. `--max-age` stops the walk at the first older commit, so one commit with a wrong clock would hide its ancestors from newer windows.
     - **The windows' sizes:** a newer commit costs about three times as much to diff as an old one, since the tree grows. With as many commits in each, the newest window took 3 s and the oldest 1 s. So the windows split the commits weighted from 1 (the oldest) to 3 (the newest).
     - **Everything ignores case:** `-i` reaches `-S` and `-G` too.
     - **Turning a question into a search:**
       - It uses guided generation (`@Generable`). Asked for text, the model wrote `git log` commands and made-up qualifiers.
       - A value the question doesn't name is dropped, and so are dates without a time word in it.
       - A path or code in the question fills the file or change the model left out.
     - **The field** sits above the graph. Return runs the search and Escape clears it; Edit ▸ Search History… (⌘F) puts the keyboard in it.
   → verify: GitEngine tests per qualifier and for their combinations; on git/git, the first results within 1 s with a commit-graph; a real run
   - Done 2026-12-03 (`feat/history-search`):
     - **GitEngine:**
       - `HistoryQuery` parses what's typed and writes it back.
       - `Git.search` runs the windows at once and reports each one's commits and its end.
       - `searchWindows` reads the commits' dates, and `windows` splits them by weight.
       - `records` streams any separator, and `stream` now uses it.
     - **AppState:**
       - `HistorySearchStore` runs a search and stops the one before.
       - It reads each walk's windows once, and fills the list every 80 ms.
       - It stops once the newest windows that are done hold 1,000 commits.
       - It turns a question into a search.
       - `RepositoryStore.search` searches what the graph shows, with its focus.
     - **Summaries:** `SearchParts` and `FoundationSearchAsker`.
     - **From the code review**, each with a test that fails without its fix, unless it's a view's:
       - `before:` was lost in every window with an end. `--until` and `--min-age` set one bound in git, and the last one given wins. Such a window now gets the earlier of the two, with `before:` read by git (`rev-parse --until=<text>`), and a window that starts after it is skipped.
       - When one window failed, the others it stopped reported themselves finished, so the store could stop early, hide the failure and show cut-short windows as complete.
       - A stop with exactly 1,000 commits across the newest windows now says that older windows may hold more.
       - Very long histories: the windows' dates are streamed. With their IDs they'd pass the 64 MB a command's output may hold at about 1.3 million commits, Linux's size.
       - Jump… and a commit link close a shown search, since only the graph shows a jump. Changing the focus runs the shown search again. Coming back to the repository selects a result.
     - **Views:**
       - The field has the ✨ button, shown when Apple Intelligence is available, and a clear button.
       - The results look like the graph's rows. Above them, "3 commits", "Searching… 2 of 8 parts of the history searched", or that only the newest 1,000 show.
       - The selected result's detail sits beside the list.
       - A result's menu has Show in Graph and its links.
     - **Tests:**
       - The parser and its round trip, the flags, and the windows: every date in one, crowded seconds, and the weights.
       - A fixture searched by each qualifier and combinations of them: `.mailmap`, paths with a space and an accent, a glob, a folder, dates, `-S` and `-G`, and the limit.
       - The windows find what one walk finds.
       - A commit with a wrong clock: the test fails with `--max-age`.
       - A bad pattern, and stopping early.
       - The store:
         - windows that end out of order still list newest first, and are read once;
         - the early stop;
         - a message search without windows;
         - clearing, a failure, and asking.
       - `SearchParts`' text, and what it keeps and completes.
       - Snapshots `history-search-light` and `history-search-dark`.
     - **git/git** (`HistorySearchPerformanceTests`, a commit-graph with Bloom filters, a load average of 7 to 20):
       - Message, author, file and date searches: the first commit after 35–138 ms.
       - `change:` with `-S`: the first within 0.11 s, and all in 2.8–3.1 s.
       - With `-G`: the first within 0.13 s, and all in 8–9.7 s, against 36 s on one core.
       - `change:bloom_filter_settings before:2021-06-01` found 15 commits in 2.1 s, the same 15 as one sequential `git log --until`.
       - The weighted windows each ended within 1.5–2.4 s.
     - **Apple Intelligence** (`SearchQuestionLiveTests`), about 2 s a question:
       - "when did we drop the merge_commit_sha field" became `change:merge_commit_sha`;
       - "commits by Junio about bloom filters" became `bloom author:Junio`;
       - "what changed in builtin/log.c last month" became `file:builtin/log.c after:2026-11-03`.
     - **Real run** in the installed app, on this repository:
       - `change:workingTreeEdits` found one commit, #111 (M7 step 4, which added it), with its detail beside it. The log read "search: change found 1 in 70 ms, first after 45 ms", and holds no query text.
       - `links file:…/Autolinks.swift` found only #112, and `M7 step author:quang` the five M7 step commits.
       - Escape emptied the field and brought back the graph and its selection. From the graph, ⌘F put the keyboard in the field.
       - ✨ turned "when did we add the workingTreeEdits stream" into `change:workingTreeEdits` in 5.6 s, without running it; Return ran it.
       - A result's right-click menu had Show in Graph and Open #111. Show in Graph closed the search and selected #111 in the graph.
       - This repository is under 2,000 commits, so it searches in one window; the windows were checked on git/git above.
       - After the review's fixes, with a throwaway branch `test/m8-focus` at #108 (deleted afterwards):
         - `M7 step` listed 5 commits; Focus ▸ test/m8-focus ran it again ("search: message found 3"), and the list showed steps 1–3.
         - Jump… ▸ HEAD closed the search and selected HEAD in the graph. Following `608701c` in a result's detail did the same for that commit.
         - Leaving for the inbox and coming back, the field still read `M7 step`, with the first result's detail beside the list.
     - The full suite: 390 tests, zero warnings.
2. [x] ⌘K speaks git, read-only. In a repository, the palette also finds branches, tags, commits (by SHA or subject), files (opening their history) and git views ("Jump to HEAD", "Search history…").
   - Tighter fuzzy matching (QA F24), so loose matches don't crowd out close ones.
   - Amended (2026-12-03):
     - **F24's example:** "ice" matched letters scattered across "Link a local clone" and "gh's active account".
     - **The rule:** a word matches as one run anywhere. Otherwise it starts a word, and each jump to a later word lands on that word's start: after a space or punctuation, a capital in camelCase, or a digit after letters. Letters can still be skipped inside a word, so "setings" finds Settings.
     - **What it reads, on git/git:** 4,876 files (`ls-files -z`, 53 ms), 1,020 tags (76 ms) and the branches, read when the palette opens in a repository. Commits are the loaded rows' subjects; a hex query of 4 or more characters also asks git for that commit.
     - Ranking that many items is measured per keystroke, and moves off the main actor if it takes more than a few milliseconds.
   - Amended while building it (2026-12-03):
     - **Measured on git/git**, with 26,096 items (4,876 files, 1,020 tags and 20,201 commits loaded, as after a deep jump), Release build:
       - comparing `Character`s, the palette took 0.92 s to open and 43 ms a key at the median (605 ms at worst);
       - each character is now folded once to a number, with ASCII read directly. Every item is scored by a two-row DP, and only the rows shown get their positions. A query keeps its best 200 results. That made it 0.17 s to open and 14 ms a key (30 ms at worst);
       - that is still above a few milliseconds, so above 2,000 items a key's ranking runs off the main actor. It now holds the main actor 13 µs a key (41 µs at worst), and its results land 14 ms later at the median (30 ms at worst). Return finishes a ranking still running, so it never picks a stale row.
     - **What comes when:** ⌘K opens at once with the pull requests, repositories, commands, the two views and the branches (0.2 ms on git/git). The loaded commits, tags and files join once read and indexed off the main actor (0.2 s).
     - **The views:** Jump to HEAD and Search History…, with their shortcuts.
   → verify: `FuzzyText` tests with the QA run's examples; palette tests per kind; a real run
   - Done 2026-12-03 (`feat/palette-git`):
     - **AppState:**
       - `FuzzyText`: F24's rule, numbers instead of `Character`s, and a score without positions.
       - `CommandPaletteStore`:
         - `add` indexes later items off the main actor and keeps the selection;
         - ranking runs off the main actor above 2,000 items;
         - a query of 4 to 64 hex digits is looked up as a commit;
         - the field's prompt names branches, tags, commits and files in a repository.
       - `RepositoryPaletteTarget` (a branch, tag, commit or file, Jump to HEAD, Search History…) and the items made from them; their IDs name the repository, so a recent item stays its own.
       - `RepositoryStore`: `paletteItems`, `readPaletteItems`, `paletteCommit`, and `request`, which the view acts on.
     - **GitEngine:** `tags(in:)` (newest first, with each tag's commit; tags of trees or blobs are left out) and `trackedFiles(in:)` (HEAD's tree, so bare repositories have files too).
     - **From the code review**, each with a test that fails without its fix:
       - Return went through the selected row's ID, so a ranking still running wasn't finished, and Return could open the previous query's row. It now finishes it, keeping a selection the arrows moved when the ranking was for added items.
       - A SHA longer than the 7 characters a row shows never matched, even once git had found it. A hex word of 4 or more characters now matches the start of a commit's whole ID, and ranks first.
       - Items read for a palette that closed and opened again, maybe in another repository, joined the new one. They're now dropped. A request made before the repository's view appears is taken when it does, once.
     - **Views:**
       - A branch, tag or commit is selected in the graph, closing a search; a file opens its history.
       - Search History… puts the keyboard in the history's field.
       - Each row shows its kind or its shortcut.
     - **Tests:**
       - F24's examples, as both a match and a score:
         - "ice" against "Link a local clone" and QA's whole account subtitle fails with the old matcher;
         - "setings", "addrep", "prs" and "wte" still match.
       - The palette in a fake repository: views at once; then tags, commits and files; a file found by two words; a commit only an ID finds; the selection kept; requests told apart.
       - Tags (lightweight, annotated, of a tree) and files with a space and an accent; a branch with no commits.
       - `PalettePerformanceTests` on git/git, opt-in.
     - **Real run** in the installed app, on this repository. The palette opened with 25 items, and "read 5 tags, 289 files" came 53–183 ms later.
       - `fuzzytext` found FuzzyText.swift, which opened its history.
       - `v0.4` found the tag, which closed that history and selected the 0.4.0 release commit in the graph.
       - `search hist` found Search History… (⌘F), which put the keyboard in the history's field.
       - `ice` listed nine results, each with "ice" in one run or as the starts of words: a linked repository whose name begins with it, LICENSE, commits such as one that "**i**s **c**h**e**cked", and an inbox pull request. No command was among them: F24's "Add Repository…" and the account switch are gone.
       - `608701c` found #85's commit, and Return selected it.
       - After the review's fixes, a whole SHA-256 ID pasted in found #96's commit, and Return selected it.
     - The full suite: 400 tests, zero warnings. The git/git benchmark didn't change.
3. [x] Repository tabs (overview decision 3). A repository's page gets tabs: History (today's graph), Branches, Tags, Stashes, Worktrees, Contributors.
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
   - Part one done 2026-12-04 (`feat/repository-tabs`): History, Branches, Tags and Worktrees. Stashes and Contributors come next, and this step is ticked after them.
     - **GitEngine:** `branchInfos(in:)`, one `for-each-ref` with 9 fields (`LC_ALL=C`), leaving out a remote's `HEAD`; an annotated tag's message; `Worktree.isBare`.
     - **GitHubAPI:** `releases(forTags:)`, 50 aliases a query; a branch's pull request now has its base (`baseRefName`).
     - **AppState:**
       - `RepositoryTab`: a tab's list is read when the tab first shows, and again after each reload. A list that can't be read says why in its tab.
       - Pull requests and releases are looked up for the rows shown, in 30 ms batches.
       - Compare opens with a base and a head: an open pull request's base, or else the default branch. Explain works on a comparison (`Change.Kind.branch`).
     - **Views:** a click selects a row; a double-click or Return shows it in History, and a branch focuses the graph on itself. A branch's menu has Show in Graph, Compare with its base, and Open Pull Request; a tag's has Open the Release on GitHub; a worktree's has Reveal in Finder and Open in the editor.
     - **From the code review**, each with a test that fails without its fix:
       - A git change made while a reload read the tabs' lists again was lost (BF-11). The lists are now read inside the reload's loop.
       - A bare repository lists itself as a worktree with no HEAD, so its row read "Detached at" and Show in Graph went nowhere. It now reads "Bare repository", with no graph action.
     - **Real run** in the installed Release build, on this repository:
       - Branches listed feat/repository-tabs and main. Tags listed v0.1.0 to v0.5.0 with their messages and releases ("Release · Latest" on v0.5.0). Worktrees showed "This folder".
       - Double-clicking v0.4.0 selected its commit in History; double-clicking main focused History on main.
       - A right-click on a row's blank area opened no menu. The whole row now takes it, and the menu then opened there.
       - Compare with origin/main from feat/repository-tabs: 1 ahead, 0 behind, 23 files. Explain read 5 parts in 122–128 s (`summary: branch files=23`). Its summary made the window's content 25,420 pt tall, off the screen. It now scrolls in a box of at most 240 pt, which a test measures, and the commit list showed below it.
       - A bare clone of this repository with a linked worktree, added for the run and removed after: its Worktrees tab read "This folder, Bare repository", its menu had no Show in Graph, and a double-click stayed on the tab. The linked worktree's row read main, and a double-click opened its commit in History.
     - **Measured on git/git** through the store, warm medians: Branches 13 ms (9 branches), Tags 26 ms (1,019), Worktrees 12 ms.
     - The full suite: 412 tests, zero warnings.
   - Part two done 2026-12-04 (`feat/stashes-contributors`): Stashes and Contributors, which finish the step.
     - **GitEngine:**
       - `stashes(in:)`: five NUL-separated fields a stash; none in a bare repository, where git refuses to list them.
       - `changes(of:in:)`: a stash's tracked files from its first parent, and its untracked files from its third parent, a root commit.
       - `contributors(in:)`: the log streamed a line a commit and counted by email after `.mailmap`, each person with their newest commit by author date.
     - **GitHubAPI:** `commitAuthors(_:owner:name:)`, 50 commits a query, the IDs only in variables.
     - **AppState:**
       - `StashStore` loads a stash's changes. Explain reads its untracked files as such (`Change.Kind.stash`).
       - Contributors' pictures are looked up for the rows in view, in 30 ms batches; one whose newest commit GitHub doesn't have gets BF-20's pushed commit.
       - `showCommits(by:)`: History, searching `author:<email>`.
     - **Views:** Stashes lists them beside the selected one's changes, its untracked files under a heading of their own; a stash's menu shows its base in the graph. Contributors lists people with their pictures, commit counts and last commit; the main thing shows their commits.
     - **From the code review**, each with a test that fails without its fix, but the first, a view's identity, which the real run below showed before and after:
       - A stash's header kept its old `stash@{n}` when another was pushed. The view now takes the stash as the list has it.
       - `author:` matched an email inside another, such as `fred@…` for `ed@…`. The email now goes in angle brackets.
       - Once Contributors had been opened, every load walked the whole history again. They're counted again only once HEAD has moved, from the tab rather than the load.
       - A picture GitHub couldn't give, not having the commit, was never asked for again. It is after the next load, which a push brings.
       - Contributors' answers, for the mapped email, went into the commit headers' pictures, which are for the email a commit was written with. They're kept apart.
     - **Real run** in the installed Release build:
       - Six tabs. This repository's Contributors: one person, 114 commits; the main thing showed History with `author:` and "author found 114".
       - A clone with two stashes, added for the run and removed after: `stash@{1}` listed README.md under Changes and `notes/tab idea.md` under Untracked, and Explain read both in 6.5 s (`summary: stash files=2`).
       - A press on a stash, which VoiceOver and Computer Use make, jumped to its base in History. It now selects the stash; the jump is in its menu.
       - A stash pushed in a terminal made the selected one `stash@{2}` while its header said `stash@{1}`. After the fix, the header followed it to `stash@{3}`.
       - A blobless clone of a public repository with 21 contributors: one query looked up 20 pictures in 1.16 s, the 21st coming from History's header. The main thing on a contributor searched `author:<…>` and found their 2 commits.
     - **Measured on git/git** through the store, Debug build: Stashes 20 ms (none), Contributors 1.08 s for 2,522 people, about as long as git's walk itself.
     - The full suite: 421 tests, zero warnings.
4. [x] Branch clean-up. Local branches whose PR was merged (by squash, rebase or merge) or closed are listed, using PR state rather than git ancestry.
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
   - Done 2026-12-04 (`feat/branch-cleanup`):
     - **GitHubAPI:** CR-13's lookup also reads each pull request's `headRefOid`.
     - **GitEngine:**
       - `isAncestor(_:of:in:)` checks with `rev-parse --verify` first, since `merge-base --is-ancestor` exits 128 when a commit is missing; nil then.
       - `deleteBranches`: `git branch -D`, which also removes the branch's settings. `--end-of-options` is added only before a name that starts with `-`, which `update-ref` can make; the shown command is the one that runs.
     - **AppState:** `BranchCleanupStore` maps each local branch to its name on GitHub (its upstream's, else its own) and gives it a verdict: deletable, HEAD's, checked out elsewhere, has newer commits, or its last commit isn't in the clone.
     - **Views:** Branches ▸ Clean Up Branches… opens a sheet with what can go and what's kept, with why, the command, and Delete; afterwards, `git branch <name> <id>` for each branch deleted.
     - **From the code review**, each with a test that fails without its fix:
       - With no gh account for the host, the lookup throws on purpose, and the sheet spun forever. It now says so, and Cancel shows while looking.
       - Git deletes the others when it refuses one, such as a branch being rebased, but the error threw away what it had deleted. Delete reads the branches again first, and leaves one that moved or was checked out since. After a refusal, it reads them once more, and reports what went, with their restore commands, next to git's message.
       - A long-lived branch, such as `develop` after a release, was offered. Deletable rows are now ticked, and the command follows the ticks. One GitHub still has starts unticked.
     - **Real run** in the installed Release build, on this repository:
       - Setup: local branches at the last commits of the squash-merged #118 and #119. Also #120's, plus a commit its pull request doesn't have (`commit-tree`), and #121's, checked out in a worktree.
       - The sheet listed #118 and #119 as deletable. It kept #120's branch ("Has commits its pull request doesn't have") and #121's ("Checked out in …"); `cleanup: 4 branches with a finished pull request, 2 deletable, in 983 ms`.
       - Unticking one made the command and the button "git branch -D feat/stashes-contributors" and "Delete 1 Branch". Ticking it again restored both.
       - Delete removed exactly those two (`cleanup: deleted 2 branches, left 0`). Running one restore command made the branch again at its commit.
       - The test branches and the worktree were then removed by hand.
     - The full suite: 426 tests, zero warnings.
5. [x] Release notes for a range, such as the last tag to HEAD. Commits are grouped by Conventional Commit type, with their PR links and authors, ready to copy as Markdown. An on-device summary paragraph is optional. Nothing is published.
   → verify: tests with a fixture history; a real run comparing this repo's v0.1.0 and v0.2.0
   - Done 2026-12-04 (`feat/release-notes`):
     - **Where:** Compare ▸ Release Notes, for the head's commits the base lacks. It opens a sheet with the Markdown to copy.
     - **GitEngine:** `releaseCommits(base:head:)` reads the head's first-parent line, `log --first-parent`, so each pull request comes once, as its squash commit or its merge. It stops at 2,000 and says so. Two more calls, for all merges at once, read the merged branches' authors and which of their tips the base already has.
     - **AppState:** `ReleaseNotes` groups by Conventional Commit type, breaking changes first: `!`, `BREAKING:`, or a `BREAKING CHANGE:` footer. A pull request comes from GitHub's "Merge pull request #N" with the title from the body, or from a trailing `(#N)`. Each line has its link and author, or the commit's link without a pull request.
     - **Left out:** the optional summary paragraph. Compare's Explain already summarizes the range on device.
     - **From the code review**, each with a test that fails without its fix:
       - Merges other than "Merge pull request #N" were dropped, GitHub's "pull request title" merges included, and with them their branches' work. Only a merge that brings in the base is left out now; any other merge is listed.
       - A merge was credited to whoever merged it. It now goes to its branch's author.
       - Any `word:` prefix was taken off, `BREAKING:` and `http:` alike. Only a known type, `!` or `BREAKING:` is taken off now.
     - **This repository's v0.1.0 to v0.2.0**, through the same code (`AGUI_NOTES_REPO=… swift test --filter ReleaseNotesLiveTests`): 54 commits, 54 entries, each with its pull request: 16 features, 18 fixes, 17 docs, 1 test, 2 chores.
     - **Real run** in the installed Release build: Compare's pickers don't open from Computer Use's background clicks, so the range came from a branch's menu. A throwaway branch at v0.5.0 ▸ Compare with origin/main, then Swap, gave "origin/main is 9 commits ahead". Release Notes listed those 9: 5 features (#116 to #122) and 4 docs, each linked. Copy wasn't pressed, to leave the clipboard as it was.
     - The full suite: 431 tests, zero warnings.
6. [x] Links with editors.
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
   - Done 2026-12-04 (`feat/editor-links`):
     - **Links:** `blame` and `history` links read the path as everything after `path=`, decoding what `open` percent-encodes. A `line`, when there is one, must be a whole number from 1. A history link without one opens the file's history.
     - **Finding the repository, before git runs:** the nearest folder above the file with a `.git` folder or file, so a submodule's or a nested repository's file belongs to it. Git runs there only once the folder is linked, as with `repo` links. After the user adds it, the link carries on to the file.
     - **The request waits for the repository:** ⌘K and links send the place through the same request, which the view now takes only once the repository is read. A blame made earlier missed its pull requests (from the code review).
     - **Blame** scrolls to the line and tints it.
     - **Open in the editor:** a diff line's menu and a blame line's menu (also their VoiceOver actions) show "Open in <editor> at Line N", as does the history's header. This applies only in a local repository, and only when the checkout has the file. Line numbers are the shown revision's.
     - **Settings ▸ Editors:** the editor picker, among those installed, plus the VS Code tasks and JetBrains tool arguments, each with Copy.
     - **The editors' forms, changed after the real run:**
       - VS Code and Cursor now run their bundled CLI, `code --goto <file>:<line>`. A `vscode://file` link makes VS Code 1.149 ask first (`security.promptForLocalFileProtocolHandling`, on by default). When VS Code isn't in front, that alert sat where Computer Use couldn't see it and held up every later open, the CLI's included.
       - `xed` runs with `DEVELOPER_DIR` set to the chosen Xcode, since xcode-select can point at the Command Line Tools, where it fails (from the code review).
       - When a tool fails, the editor opens the file at the top.
     - **Real run** in the installed Release build:
       - VS Code's task, pasted from Settings into a throwaway repository's `.vscode/tasks.json`, ran on `sub dir/café & co #1.txt` at line 30. The app asked to add the folder, naming the nested repository, not the linked one around it. Add Repository went on to that file's blame at line 30, its row tinted, with its commit, "fix: change line 30".
       - A history link for this repository's `Stashes.swift` at line 20 opened its line history straight away: one commit, #119. The header offered "Open in Visual Studio Code", and the diff line's menu "Open in Visual Studio Code at Line 20".
       - With the app quit, a blame link launched it, waited for the repository, then opened the blame with #119 on each line.
       - Settings ▸ Editors listed this Mac's five editors.
       - "Open in Cursor" from the history header ran `cursor --goto` and opened the file at Ln 30, Col 1, its path's space, `&`, `#` and `é` intact.
       - VS Code itself: the first test, through the old `vscode://` link, left its prompt open in the running VS Code, which holds up its opens until it's answered.
       - So, on 2026-12-04, the app was launched with `open --env VSCODE_PORTABLE=<empty temporary folder>`, which the `code` it runs inherits. "Open in Visual Studio Code" started a separate VS Code, which opened `café & co #1.txt` at Ln 30, Col 1.
     - The full suite: 438 tests, zero warnings.
7. [x] (Could) Timeline: a chart of a file's or the repository's commits over time, with one row per author. A dot's size is the change's size, and selecting a dot opens the commit. It's drawn with Swift Charts.
   - Amended after measuring (2026-12-03, git/git):
     - Sizes for the whole history take 36 s (`log --numstat`).
     - A file's whole history with sizes takes 1.4 s (`builtin/log.c`, with `--follow`), and the repository's newest 2,000 commits 1.2 s.
     - So the repository chart shows the newest 2,000 commits; a file's shows its whole history.
   → verify: snapshot, light and dark; on git/git, the repository chart measured
   - Done 2026-12-04 (`feat/timeline`):
     - **GitEngine:** `timeline` reads, in one `log --use-mailmap --numstat -z`, each commit's author, date, subject and size, merges against their first parent. A file's follows renames. It reads one more than asked, to say whether there are more.
     - **Where:**
       - the repository's new Timeline tab, HEAD's newest 2,000 commits, read when the tab is first shown and again once HEAD moves;
       - a "Commits | Timeline" switch in a file's history, its whole history.
       - With seven tabs, the tab bar becomes a menu where the column is too narrow for the segments, rather than widen the window.
     - **The chart:**
       - a row per person, after `.mailmap`, busiest first; past 12, everyone else shares a last row;
       - a dot's area grows with the square root of its lines changed;
       - hovering shows the commit, and a click opens it: in History from the tab, and selected and scrolled to in the file's list.
       - A few commits whose author dates are far older than the rest aren't drawn, and the caption says how many: git/git's newest 2,000 hold one from 2019 among 2025–26 ones.
     - **From the code review**, each with a test that fails without its fix:
       - A file's history paged with `--skip`, which `--follow` can't do: `--skip` counts every commit git walks and skips the renames among them, so pages repeated commits, then stopped at the rename. The list now reads again from the start for more, and a commit chosen on the timeline is read up to at once.
       - The timeline's failure hid the list. It's now its own.
       - An unborn HEAD emptied a file's timeline opened from a commit.
       - An author with an empty email shared the others' row ID.
       - The date range left out the oldest 1% of every history, its first commit included. It now cuts only dates far from the rest.
       - A row clicked while the list read back to a chosen commit was scrolled away from once the read landed. Only a target that's still the selection is scrolled to now (seen in a real run).
     - **Measured on git/git** in the installed Release build:
       - the Timeline tab read 2,000 commits in 1,504–1,561 ms;
       - `builtin/log.c`'s timeline read 612 commits back to 2005 in 1,376 ms, across its two renames.
       - A click on Linus Torvalds' 2006 dot read the list back from 500 commits to that one, then selected and scrolled to "Add "named object array" concept".
       - `Makefile`'s 2,369 commits, back to April 2005, read in 1,575 ms. A click on its oldest dot, then on the list's second row before the read landed, left the list at the top with that row shown.
     - **This repository:** the tab read 120 commits in 97 ms, its first commit drawn. A dot opened its commit in History. README.md's timeline showed its 16 commits, as `git log --follow` does, and a dot selected #31 in the list.
     - Snapshots in light and dark. The full suite: 448 tests, zero warnings.

## Done when

- A content search over a big repository returns its first results within a second.
- Branches, tags, stashes, worktrees and contributors each take one click to see.
- Merged branches can be cleaned up safely in one step.
- An editor can open the app at the line being read, and the app can send it back.

## Release

- **v0.6.0**, published 2026-12-04:
  - Tag `v0.6.0` on `5fea6e3` (#128: version 0.6.0, build 6, and M8's features, ⌘K's git items and ⌘F in the README). `release.yml` run 47284194043 drafted it.
  - `AnotherGitUI-0.6.0.zip`: 9,921,099 bytes, SHA-256 `acd9cbf3f26a1a9ae6661f80c05cae409d6ccd5f329fa92b06506278da332a60`, CDHash `bcc6ec4a55b6af33658a4dabedccb5f9d5426b84`. Signed `adhoc,runtime`, `x86_64 arm64`, no sandbox, version 0.6.0 (6).
  - **Real run of that exact app**, on this repository:
    - It opened on this repository, where it was quit. The tabs ran from History to Timeline, and HEAD's row read "Current branch main, up to date with origin/main, Tag v0.6.0", on #128's commit.
    - Timeline read "HEAD's 124 commits, Dec 1–4, 2026", one row. A dot opened #126's commit in History.
    - `release file:project.yml` found 7 commits, the same as `git log -i --grep=release -- project.yml`.
    - Settings ▸ Editors showed the picker on Visual Studio Code and both snippets. Settings ▸ Updates read "You have the newest release, 0.6.0."
    - The icon is in the bundle (`AppIcon`).
  - The published asset's SHA-256 and CDHash equal the tested app's.

## Open questions

- Is the Timeline worth building in this roll-out? Answered 2026-12-03: yes, last, and kept to what's cheap to read (step 7).
