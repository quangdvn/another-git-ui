---
name: git-cli
description: Use when implementing, testing or debugging local git features in the GitEngine module - commit graph/log paging, file and line history, blame, diffs, status, branch compare, PR worktrees - running the git CLI safely and fast and parsing its machine-readable output.
---

# git-cli: local git engine rules

## Invocation

- The app always runs `/usr/bin/git` (Apple Git 2.54 here); there's no Settings field for it (`AppModel.init` builds `Git(runner:)` with the default path). Check `git --version` at launch.
- Object IDs are SHA-1 (40 hex) or SHA-256 (64 hex); this repo is SHA-256. Read the format with `git rev-parse --show-object-format`. Never hard-code a 40-character length or a 40-zero null ID.
- Always run `git -C <worktree> …`; for a bare repo, pass `--git-dir=<path>`. Never rely on the process's current directory.
  - Some environments refuse implicit bare-repo discovery. For example, agent shells on this machine inject `GIT_CONFIG_COUNT`/`GIT_CONFIG_KEY_n` with `safe.bareRepository=explicit`.
- Child environment: `GIT_OPTIONAL_LOCKS=0`, `GIT_TERMINAL_PROMPT=0`, `GIT_PAGER=cat`. `GIT_OPTIONAL_LOCKS=0` matters most: a status refresh must not take `index.lock` while the user works in a terminal or IDE.
  - Porcelain `git diff` against the worktree ignores it: on a file whose time changed but not its content, it refreshes the index and writes it, taking `index.lock` (Apple Git 2.54, 2026-12-03). Pass `-c diff.autoRefreshIndex=false`, and limit the diff to the paths `status` listed: without the refresh, such a file shows in `--name-status` but not in `--numstat` or `-p`.
  - Agent shells on this machine export `GIT_OPTIONAL_LOCKS=0` too, so a test of this must clear inherited `GIT_*`, as `Fixture` does. Git compares file times in whole seconds here, so a test makes a stale index by setting a file's time seconds back, not by rewriting it.
- Pass `-c color.ui=never -c core.quotepath=off -c core.fsmonitor=false -c log.showSignature=false`.
  - A repository's own config can name an fsmonitor command, which git runs on index refreshes.
  - Signature checks run gpg on every commit.
  - `GitEngine.Git.command` adds these flags and also clears inherited `GIT_DIR`, `GIT_WORK_TREE` and `GIT_INDEX_FILE`.
- Each git process costs ~10–20 ms here: the `/usr/bin/git` xcrun shim adds ~9 ms over the developer directory's git. Run independent commands concurrently (`async let`).
- SSH remotes can use host aliases (`git@work-github:owner/name.git`).
  - `ssh -G <alias>` prints the real `hostname` from `~/.ssh/config` without connecting, plus the `identityfile` lines ssh would try (`~/…` unexpanded). CR-03 matches `<identityfile>.pub` against each account's own `GET /user/keys` to find a clone's account; private keys are never read.
  - Normalize `ssh.github.com` (GitHub's SSH on port 443) to `github.com`.
  - Pass a host to ssh only after checking it's `[A-Za-z0-9][A-Za-z0-9._-]*`, so a repository's config can't smuggle in an option such as `-E <file>`.
  - Never keep or log remote URLs: they can carry credentials.
- Parse only machine-readable formats: `-z`, `--porcelain=v2`, or `--format` with `%x00`/`%x1f` separators. Never parse human-readable output.
- Stream output as an AsyncSequence of records and render progressively. Cancel the process when the view disappears.
- Read-only by default. Commands that write (`fetch`, `checkout`, `worktree add`, `commit-graph write`, `gc`, `maintenance`) run only after an explicit user action, with a confirmation that names the command.

## Recipes (R = repo path)

| Need | Command |
|---|---|
| Graph page | `git -C R log --topo-order -z --decorate=full --format='%H%x00%P%x00%an%x00%ae%x00%at%x00%D%x00%s' -n 500 --skip=N --branches --remotes [HEAD] --`. Split on NUL and take 7 fields per commit. Add `HEAD` only when it's detached: it fails on an unborn branch, while `--branches --remotes` on an empty repo prints nothing and exits 0. `--all` would also walk `refs/notes` and `refs/stash`. Tags show through `%D`, so don't walk `--tags` |
| Commit metadata | `git -C R show -s --format='%b%x00%cn%x00%ce%x00%ct' <sha> --` (the subject and author come from the log page) |
| Commit changes | Compare with the first parent by naming both trees: `diff-tree -r -z --name-status -M --no-commit-id <parent> <sha> --` for the files, and `diff-tree -p -M --no-commit-id --no-ext-diff --no-textconv <parent> <sha> --` for the patch. For a root commit, use `--root <sha>`. `-m --first-parent` still prints one diff per parent. Cut the patch at `diff --git` lines, as bytes, and match the sections to the name-status entries by order: `---`/`+++` add a TAB after a path that contains a space. A partial clone fetches the trees on the first diff (2.1 s on git/git, then 58 ms) |
| File history | `git -C R log --follow -z --name-status -M --format=%x1e<commit fields> -n N --skip=S <rev> -- <path>`. Cut the output at 0x1E. Each part holds the 7 fields, then the `-z` terminator plus `\n`, then a NUL-separated status and path(s), so a rename shows the old path. A merge comes without a status |
| Line history | `git -C R log -L <start>,<end>:<path> --no-ext-diff --no-textconv --format=%x1e<commit fields>%x00 -n N <rev> --`. It lists only the commits that changed those lines (as they are at `<rev>`), each followed by a patch for the range. Trace a deleted line from the parent, under its old path |
| Blame | Read the file first with `git -C R cat-file blob <rev>:<path>` (raw; strip `\r`). Then stream `git -C R blame --incremental -M -C <rev> -- <path>`: entries arrive out of order as `<id> <orig> <final> <count>`, then the commit's `author*`/`committer*`/`summary` the first time it appears, optional `previous`/`boundary`, and a `filename` line that ends each entry and keeps the old path from before a rename. A root commit is marked `boundary`. 568 lines take 99 ms (36 ms without `-C`) |
| Status | `git -C R status --porcelain=v2 -z --branch` |
| Working changes (M7) | `status --porcelain=v2 -z`: `1 XY …8 fields… path`, `2 XY …9 fields… path` NUL `origPath`, `u XY …10 fields… path`, `? path` (a whole untracked folder as `dir/`); X is the index side, Y the worktree's, `.` unchanged. Both diffs: `diff --no-color --submodule=short --src-prefix=a/ --dst-prefix=b/ --diff-filter=u`, since porcelain `diff` reads the user's `color.diff` and `diff.submodule` (`log` prints a submodule without a `diff --git` line), and `u` leaves out a conflict's `U` entry and its `* Unmerged path` line. Staged: `--cached`. Unstaged: `-c diff.autoRefreshIndex=false --literal-pathspecs diff … --ours -- <status's changed and conflicted paths>`; `--ours` diffs a conflict against our side, markers and all. Match `--numstat` and `-p` sections to `--name-status` by path, never by place: a type change prints two sections (a deletion, then a creation), and a file whose time changed but not its content shows in `--name-status` alone. A `diff --git` line's path is in quotes with C escapes when it has `"`, `\` or a control character; a rename's is on `rename to`. Untracked files are read from disk |
| Compare | Run these at once, naming refs in full (`refs/heads/x`):<br>• Counts: `rev-list --left-right --count base...head` prints `behind<TAB>ahead`.<br>• Lists: `log -z … -n N head-ref..base-ref` and `log -z … base-ref..head-ref`.<br>• Fork point: `merge-base base head` (exit 1 when the histories share no commit).<br>• Files: the commit-changes recipe from the merge base to head.<br>For the pickers, `for-each-ref --sort=-committerdate --format=%(refname)%00%(HEAD) refs/heads refs/remotes refs/tags`; the default base is `symbolic-ref -q --short refs/remotes/origin/HEAD` |
| Repo info | `git -C R rev-parse --is-bare-repository --show-object-format --absolute-git-dir --show-toplevel` (one process for a worktree; `--show-toplevel` fails in a bare repo, so retry without it, then with `--git-dir=R`). Head: `symbolic-ref -q --short HEAD` plus `rev-parse -q --verify HEAD`. Don't use `HEAD^{commit}`: the peel adds ~30 ms. Remotes: `config -z --get-regexp '^remote\..+\.url$'` |
| PR worktree (user action) | `git -C R fetch --no-tags <remote> pull/<n>/head`, read `rev-parse --verify FETCH_HEAD^{commit}`, then `worktree add --detach <dir> <commit>`. No refs are created. To check out again, run `git -C <dir> checkout --detach <commit> --`. `worktree list --porcelain -z` gives NUL-separated `worktree <path>`, `HEAD <id>`, `branch <ref>` or `detached`, ended by an empty field, with resolved (`/private/var/…`) paths. A bare repository lists itself first as `worktree <path>` and `bare`, with no `HEAD`: it has no commit to show. `worktree remove --force <dir>` deletes the folder |
| Jump (M7) | A target's commit: `rev-parse -q --verify --end-of-options <text>^{commit}` (`--end-of-options` keeps typed text from being read as an option), `@{upstream}`, `merge-base HEAD <default branch>` (exit 1: no shared history), or `rev-list -1 '--before=<epoch> +0000' <walk>` for a date. Its place: stream `rev-list --topo-order <walk>` and stop at it. Then one `log --skip=<loaded> -n <place − loaded + margin>`; not page after page |
| Branch state (M7) | Every local branch: `for-each-ref --format=%(refname)%00%(upstream:short)%00%(upstream:track,nobracket) refs/heads` with `LC_ALL=C` (gettext builds translate the track); the track is empty when in sync, else `ahead 2`, `behind 1`, `ahead 2, behind 1` or `gone`. HEAD's unpushed (`<`) and unpulled (`>`) commits: `rev-list --left-right -n N HEAD...@{upstream} --`, exit 128 without an upstream. About 55–80 ms each on git/git |
| Branches and tags (M8 tabs) | Branches: `for-each-ref --sort=-committerdate --format=%(refname)%00%(HEAD)%00%(upstream:short)%00%(upstream:track,nobracket)%00%(worktreepath)%00%(objectname)%00%(committerdate:unix)%00%(authorname)%00%(subject) refs/heads refs/remotes` with `LC_ALL=C`; `%(worktreepath)` is where a branch is checked out, and a remote's `HEAD` symref is listed too (skip it). Tags: `for-each-ref --sort=-creatordate --format=%(refname:strip=2)%00%(objecttype)%00%(objectname)%00%(*objecttype)%00%(*objectname)%00%(creatordate:unix)%00%(contents:subject) refs/tags`; a lightweight tag's `contents:subject` is its commit's, so keep it only when `objecttype` is `tag`. git/git's `junio-gpg-pub` tags a blob and is left out. Through the store on git/git (warm medians, 2026-12-04): 9 branches 13 ms, 1,019 tags 26 ms, worktrees 12 ms |
| Stashes and contributors (M8 tabs) | Stashes: `stash list -z --format=%gd%x00%H%x00%P%x00%ct%x00%gs`, five fields a stash, each ended by a NUL; nothing when there are none, and a failure in a bare repository ("must be run in a work tree"). A stash's diff is the commit-changes recipe from its first parent; `stash -u`'s untracked files are its third parent, a root commit (`--root`). `stash show -p --include-untracked` ignores `--src-prefix`/`--dst-prefix`. Contributors: stream `log --use-mailmap --format=%H%x00%aN%x00%aE%x00%at HEAD --`, a line a commit, and count by email: git/git's 83k commits and 2,522 people take ~1.1 s, so count again only once HEAD moves. `--author=` matches a substring of `Name <email>`, even with `--fixed-strings`: put an email in angle brackets to match one person |
| Branch clean-up (M8) | Ancestry: `rev-parse -q --verify <id>^{commit}` first (exit 1 when missing), then `merge-base --is-ancestor <a> <b>` (0 yes, 1 no; 128 for a missing object). Delete with `branch -D`: `-d` refuses squash-merged branches, and `branch` removes the branch's settings, which `update-ref -d` leaves. `update-ref` can make `refs/heads/-x`, so put `--end-of-options` before such a name. Git refuses a branch checked out or being rebased or bisected in any worktree, but deletes the others and exits 1, so read the branches again after a failure. `%(worktreepath)` is empty for a worktree whose HEAD is detached, as during a rebase |
| Change sizes (M7) | `log --no-walk=unsorted --numstat -z --diff-merges=first-parent --format=%x1e%H <ids> --`: per commit `0x1E <id> NUL`, then `added TAB deleted TAB path NUL` per file, the first after a `\n`. A rename has an empty path, then the old and new paths; a binary file has `-` counts. 45–52 ms for 40 commits; too slow inside a 500-commit page (179 ms against 46) |
| History search (M8) | `log -z --format=<commit fields> <flags> <walk> -- [<pathspec>]` in date order. Flags: `--fixed-strings -i --all-match --grep=…` (several `--grep`s are OR without `--all-match`), `--use-mailmap --author=…` (then it matches the mapped identity), `--since`/`--until`, `-S…` or `-G…` with `--no-textconv`. `--author` and `--grep` combine with AND, `-i` makes `-S` and `-G` ignore case too, and `-n` counts matches. A `:(literal)` pathspec keeps the Bloom filters' speed. Pickaxe uses one core: git/git's whole history takes 17.6 s with `-S` and 36 s with `-G`. So `change:` runs 8 commit-date windows at once, from `rev-list --timestamp <walk>` (0.6 s): `-S` then takes 2.3–3.1 s, the first match within 0.15 s. Bound them with `--since-as-filter=@<lo>` and `--min-age=<hi>`, not `--max-age`, which stops the walk at the first older commit, so one with a wrong clock hides its ancestors. `--until` and `--min-age` set one bound, and the last one given wins: combine a window's end with `before:` as the earlier of the two, resolved with `rev-parse --until=<text>` (it prints `--min-age=<seconds>`). Newer commits cost about 3× more to diff (bigger trees), so weigh them 1 to 3 when cutting the windows |
| Stashes (M8) | `stash list -z --format=%gd%x00%H%x00%P%x00%ct%x00%gs` prints nothing and exits 0 when there are none. A stash's files: the commit-changes recipe against its first parent, plus its third parent (the untracked files, if any) as a root commit. `stash show -p` ignores `--src-prefix`/`--dst-prefix` |
| Contributors (M8) | `log --use-mailmap -z --format=%H%x00%aN%x00%aE%x00%at HEAD --`, counted in the app (0.9 s on git/git, like `shortlog -sne`, which prints prose). The first record per person is their newest commit |
| Commit-graph present? | `rev-parse --git-path objects/info` (relative to R in a worktree), then look for `commit-graph` or `commit-graphs/commit-graph-chain`. Treeless clone: `config --get-regexp '^remote\..+\.partialclonefilter$'` contains `tree:0` |

## Performance (measured on git/git: 86,479 commits, 1,020 tags, Apple Silicon)

- First page of the graph recipe (`--topo-order -n 500 --branches --remotes`), measured 2026-12-02:
  - Without a commit-graph, about 0.8 s. Git walks the whole history first, so `-n` and `--skip` don't help.
  - With a commit-graph, 70–80 ms at any `--skip`.
  - Walking `--tags` as well adds ~110 ms.
- Lane width: git/git keeps 106–129 lanes open at once on `master` (279 with its remotes), because its topics fork from old commits. `GraphLayout` folds lanes from 12 on into one overflow column.
- The first touch after the machine idles is 2–3× slower: 223 ms, then 137 ms after a 300 ms CPU spin, then 74 ms warm. Take the median of several runs when timing.
- A full `--all --topo-order` log takes 2.26 s without a commit-graph and 0.87 s with one, producing 14 MB of output.
- So page or stream; never hold the full history in memory.
- A jump 20,000 commits deep (2026-12-03, commit-graph, Release build): 0.69–0.74 s through the store, against 2.5 s for 41 pages of 500 with `--skip`. git/git's own HEAD (`master`) is 526 commits down the walk, behind `seen` and `next`, so opening it needs that path too.
- If `<git-dir>/objects/info/commit-graph` is missing, offer an explicit "Optimize repository" action that runs `git commit-graph write --reachable --changed-paths`.
  - Drop `--changed-paths` on a treeless partial clone (`remote.<name>.partialclonefilter` is `tree:0`). Its Bloom filters need every tree, which git then fetches from the remote one by one. Without the flag, git/git takes 2.6 s.

## Testing

- Build fixture repos in temp dirs inside the tests: `git init -b main`, then scripted commits with fixed `GIT_AUTHOR_DATE`, `GIT_COMMITTER_DATE`, names and emails so SHAs are deterministic. Never depend on the user's repos.
- Cover:
  - paths with unicode or spaces
  - merges and octopus merges
  - renames
  - an empty repo
  - detached HEAD
  - a shallow clone
  - a bare repo opened via `--git-dir`
  - a SHA-256 repo (`git init --object-format=sha256`)
