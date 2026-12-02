# CR-09: switch branches from the repository header

Requested by the owner on 2026-12-03: "if I click on the branch name, I can select other branch to switch (also switch actual branch on git) << Does this make sense?" Status: done 2026-12-03 (`feat/switch-branches`).

## Answer

Yes. It's the git write people most often open a GUI for.

It's the first one in the repository view, so it follows the AGENTS.md rule for writes: it runs only after an explicit user action, and it never forces or discards anything.

The roll-out 2 draft plans it in M12 ("Safe local writes", step 3). This CR brings only the switch forward, with M12's rule of refusing uncommitted changes. M12 keeps creating branches, stash-on-request, fetch, pull, push and the undo journal.

## Change

- **The menu.**
  - The branch chip in the repository header becomes a menu.
  - It lists the local branches, most recently committed first, with a checkmark on the current one.
  - A "Remote Branches" submenu lists the remote branches that have no local branch yet. Picking one creates the local tracking branch, as `git switch <name>` does.
  - Long lists show the 20 most recent and say how many more there are.
- **Switching.**
  - Picking a branch runs `git -C <path> switch <branch>`, never with `--force` or `--discard-changes`.
  - If tracked files have uncommitted changes, the app doesn't switch. It explains, in a sheet, that those changes have to be committed or stashed first. Untracked files don't block a switch, unless git itself refuses.
  - On failure (for example, the branch is checked out in another worktree), the app shows git's message.
  - On success the repository reloads its HEAD, refs and graph.
- **When there's no menu.** Bare repositories show the chip without a menu. A detached HEAD lists the branches, so the user can get back on one.

## Steps

1. [x] GitEngine:
   - `branches()`: `for-each-ref --sort=-committerdate`, local and remote, NUL-separated;
   - `hasTrackedChanges()`: `status --porcelain=v2 --untracked-files=no`;
   - `switchBranch(_:)`.
2. [x] AppState: a `switchBranch` action on the repository store. It checks for changes, switches, reloads, and keeps a user-facing error.
3. [x] AppUI: the chip becomes a `Menu` with local branches, a Remote Branches submenu and the "more" note; the error and uncommitted-changes alerts.

→ verify:
- Tests against a real temporary repository: the branch listing and its order; a switch; a remote branch creating its tracking branch; a refusal with a modified tracked file; git's message for a branch checked out in another worktree.
- A real run (Computer Use) on a throwaway clone:
  - switch, and the header and graph follow;
  - switch back;
  - a dirty tree is refused, with nothing lost.

- Done 2026-12-03:
  - A local branch switches with `--no-guess`, so git never makes a branch up from a remote one. A remote branch switches with `--track <full ref>`, which creates the local branch named after it.
  - The Remote Branches submenu leaves out remote branches that a local branch tracks or is named after; switching to those would collide.
  - Switches are logged without branch names: `branches: switched to a local branch`, `… didn't switch, tracked files have changes`, `… failed`.
  - Found in the real run and fixed: after a switch, the selected commit's detail kept its old ref pills, because the view was keyed by the commit's ID only. It's now keyed by the whole commit, refs included.
- Evidence:
  - `BranchTests`, against real temporary repositories:
    - the order, and the remote-branch filter;
    - a switch, and a tracking branch from a remote one;
    - tracked against untracked changes;
    - git's message for a branch used by another worktree.
  - `aSwitchIsRefusedWhileTrackedFilesHaveChanges`: with a modified tracked file, the store never runs `git switch`.
  - `branchMenuRendersInLightAndDark`: the chip still looks like the pill.
  - A real run of the installed build on a throwaway clone of this repository (Computer Use):
    - **Remote branch.** The menu listed `feat/switch-branches`, checked, and a Remote Branches submenu of 8, newest first. Picking `origin/main` switched: git reported `main`, tracking `origin/main`, with a clean tree, and the header showed `main`.
    - **Switching back.** Picking `feat/switch-branches` switched back. The detail's ref pills followed after the fix.
    - **Dirty tree.** With `README.md` edited, picking `main` showed "Commit or stash your changes first". The branch and the file, checked by its SHA-256, were unchanged.
    - **Another worktree.** With `main` checked out in another worktree, the alert "Couldn't switch to main" showed git's message, `'main' is already used by worktree at …`, and nothing changed.

## Done when

The header's branch chip switches branches safely, and the view always shows the branch that's really checked out.
