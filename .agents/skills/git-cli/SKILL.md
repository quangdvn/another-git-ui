---
name: git-cli
description: Use when implementing, testing or debugging local git features in the GitEngine module - commit graph/log paging, file and line history, blame, diffs, status, branch compare, PR worktrees - running the git CLI safely and fast and parsing its machine-readable output.
---

# git-cli: local git engine rules

## Invocation

- Use `/usr/bin/git` (Apple Git 2.54 here) or the path set in Settings. Check `git --version` at launch.
- Object IDs are SHA-1 (40 hex) or SHA-256 (64 hex); this repo is SHA-256. Read the format with `git rev-parse --show-object-format`. Never hard-code a 40-character length or a 40-zero null ID.
- Always run `git -C <worktree> …`; for a bare repo, pass `--git-dir=<path>`. Never rely on the process's current directory.
  - Some environments refuse implicit bare-repo discovery. For example, agent shells on this machine inject `GIT_CONFIG_COUNT`/`GIT_CONFIG_KEY_n` with `safe.bareRepository=explicit`.
- Child environment: `GIT_OPTIONAL_LOCKS=0`, `GIT_TERMINAL_PROMPT=0`, `GIT_PAGER=cat`. `GIT_OPTIONAL_LOCKS=0` matters most: a status refresh must not take `index.lock` while the user works in a terminal or IDE.
- Pass `-c color.ui=never -c core.quotepath=off`.
- Parse only machine-readable formats: `-z`, `--porcelain=v2`, or `--format` with `%x00`/`%x1f` separators. Never parse human-readable output.
- Stream output as an AsyncSequence of records and render progressively. Cancel the process when the view disappears.
- Read-only by default. Commands that write (`fetch`, `checkout`, `worktree add`, `commit-graph write`, `gc`, `maintenance`) run only after an explicit user action, with a confirmation that names the command.

## Recipes (R = repo path)

| Need | Command |
|---|---|
| Graph page | `git -C R log --topo-order -z --format='%H%x00%P%x00%an%x00%ae%x00%at%x00%D%x00%s' -n 500 [--skip N] [--all]`. Split on NUL and take 7 fields per commit |
| Commit metadata | `git -C R show -s --format='%H%x00%P%x00%an%x00%ae%x00%at%x00%B' <sha>` |
| Commit patch | `git -C R diff-tree -p -M --root --no-commit-id <sha>` (merge commits: add `--cc`) |
| File history | `git -C R log --follow -z --format=… -- <path>` |
| Line history | `git -C R log -L <start>,<end>:<path> --format=…`. The output includes patches; parse the hunk headers |
| Blame | `git -C R blame --porcelain -M -C <rev> -- <path>`. `--incremental` streams results |
| Status | `git -C R status --porcelain=v2 -z --branch` |
| Compare | `git -C R log --left-right --format=… A...B` and `git -C R diff --stat -z A...B` |
| Repo info | `git -C R rev-parse --show-toplevel --git-dir --is-bare-repository --abbrev-ref HEAD` |
| PR worktree (user action) | `git -C R fetch origin pull/<n>/head`, then `git -C R worktree add --detach <dir> FETCH_HEAD`. Creates no refs |

## Performance (measured on git/git: 86,479 commits, Apple Silicon)

- First 500 commits take 114 ms.
- A full `--all --topo-order` log takes 2.26 s without a commit-graph and 0.87 s with one, producing 14 MB of output.
- So page or stream; never hold the full history in memory.
- If `<git-dir>/objects/info/commit-graph` is missing, offer an explicit "Optimize repository" action that runs `git commit-graph write --reachable --changed-paths`.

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
