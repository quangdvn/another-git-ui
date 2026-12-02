# CR-09: switch branches from the repository header

Requested by the owner on 2026-12-03: "if I click on the branch name, I can select other branch to switch (also switch actual branch on git) << Does this make sense?" Status: open.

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

1. [ ] GitEngine:
   - `branches()`: `for-each-ref --sort=-committerdate`, local and remote, NUL-separated;
   - `hasTrackedChanges()`: `status --porcelain=v2 --untracked-files=no`;
   - `switchBranch(_:)`.
2. [ ] AppState: a `switchBranch` action on the repository store. It checks for changes, switches, reloads, and keeps a user-facing error.
3. [ ] AppUI: the chip becomes a `Menu` with local branches, a Remote Branches submenu and the "more" note; the error and uncommitted-changes alerts.

→ verify:
- Tests against a real temporary repository: the branch listing and its order; a switch; a remote branch creating its tracking branch; a refusal with a modified tracked file; git's message for a branch checked out in another worktree.
- A real run (Computer Use) on a throwaway clone:
  - switch, and the header and graph follow;
  - switch back;
  - a dirty tree is refused, with nothing lost.

## Done when

The header's branch chip switches branches safely, and the view always shows the branch that's really checked out.
