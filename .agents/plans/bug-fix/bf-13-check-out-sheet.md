# BF-13: the Check Out sheet's copied command breaks

Found in the QA run on 2026-12-02 (F11). Status: fixed 2026-12-03 (`fix/check-out-commands`).

## Symptom and cause

- **The copied command breaks in a shell.** `CheckOutPlan.commands` joins its arguments without quoting. The worktree folder is under `~/Library/Application Support/…`, so the space splits the path when the command is pasted.
  - The worktree Remove… confirmation names its path the same way.
- **The path's copy button says "Copy command".** The result sheet shows the worktree's path in a `CommandChip`, whose button always says "Copy command".
- **"Reveal in Finder" looked disabled.** The code doesn't disable it. The real run will show whether it works and only looks inactive, or doesn't work.
- **Not a bug:** a pull request's worktree shows in its repository's worktrees menu, not as a sidebar row. That's the design (M3); no change.

## Steps

1. [x] One shell-quoting helper, used by every command the app shows or copies: Check Out, Remove…, Optimize….
   - Arguments made only of safe characters stay as they are.
   - Others are single-quoted, with `'` written as `'\''`.
2. [x] `CommandChip` takes its copy label, so a path says "Copy path".
3. [x] Reveal in Finder: checked in the real run, and fixed if it doesn't work.

→ verify:
- A test passes quoted commands through `/bin/sh` and gets each argument back whole: a path with a space, a quote and a dollar sign, and a plain one.
- A real run with Check Out… on one of this repository's pull requests:
  - the copied command, pasted into a shell after `printf '%s\n'`, prints the worktree path on one line;
  - the result sheet says "Copy path";
  - Reveal in Finder opens the folder.

- Evidence:
  - Test `commandLinesSurviveAShell`: `/bin/sh` gets back every argument whole, with spaces, quotes, `$` and an empty one.
  - A real run of the installed build (Computer Use), 2026-12-03, Check Out… on #40:
    - the sheet showed `worktree add --detach '/Users/…/Application Support/AnotherGitUI/Worktrees/…/pr-40' FETCH_HEAD`, the plain repository path unquoted;
    - the copied command, after `printf '%s\n'` in `sh`, printed the worktree path on one line;
    - the result sheet's chip says "Copy path";
    - Reveal in Finder opened the Worktrees folder with `pr-40` in it. It used the default style and looked disabled next to the prominent buttons; it now has the glass style of the other actions.

## Done when

Every command the app offers to copy works when pasted.
