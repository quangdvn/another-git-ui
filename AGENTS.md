# Agent Guidelines

## Agent thinking

- ALWAYS run `date '+%Y-%m-%d %H:%M:%S %Z'` at the beginning of every session
- Plans related to this project are located in `.agents/plans/**` (shared and committed): one folder per roll-out, `roll-out-<n>/`, each starting with its `00-overview.md`, the change requests that amend them in `change-request/cr-*.md`, and bug fixes in `bug-fix/bf-*.md`
- Skills related to this project are located in `.agents/skills/**` (shared, committed)
- DO NOT try to generate verbose markdown unless it's explicitly requested by the user
- When you run a CLI command on your behalf, ALWAYS wait for the response of the final output, without hallucinating that the output is cut-off

## Agent Memory Ledger

### Continuity Ledger (compaction-safe)

- Contain a single Continuity Ledger for this workspace in `./.agents/<agent_name>/CONTINUITY.md`, for each agent. The ledger is the canonical session briefing designed to survive context compaction; do not rely on earlier chat text unless it's reflected in the ledger.
- `agent_name` can be cursor, claude_code, codex, github_copilot, etc

### How it works

- At the start of every assistant turn: read `./.agents/<agent_name>/CONTINUITY.md`, update it to reflect the latest goal/constraints/decisions/state, then proceed with the work.
- Update `./.agents/<agent_name>/CONTINUITY.md` again whenever any of these change: goal, constraints/assumptions, key decisions, progress state (Done/Now/Next), or important tool outcomes.
- Keep it short and stable: facts only, no transcripts. Prefer bullets. Mark uncertainty as `UNCONFIRMED` (never guess).
- If you notice missing recall or a compaction/summary event: refresh/rebuild the ledger from visible context, mark gaps `UNCONFIRMED`, ask up to 1-3 targeted questions, then continue.

### `./.agents/<agent_name>/functions.update_plan` vs the Ledger

- `./.agents/<agent_name>/functions.update_plan` is for short-term execution scaffolding while you work (a small 3-7 step plan with pending/in_progress/completed).
- `./.agents/<agent_name>/CONTINUITY.md` is for long-running continuity across compaction (the "what/why/current state"), not a step-by-step task list.
- Keep them consistent: when the plan or state changes, update the ledger at the intent/progress level (not every micro-step).

### In replies

- Begin with a brief "Ledger Snapshot" (Goal + Now/Next + Open Questions). Print the full ledger only when it materially changes or when the user asks.

### `./.agents/<agent_name>/CONTINUITY.md` format (keep headings)

- Goal (incl. success criteria):
- Constraints/Assumptions:
- Key decisions:
- State:
  - Done:
  - Now:
  - Next:
- Open questions (UNCONFIRMED if needed):

## Agent Behaviour

Behavioral guidelines to reduce common LLM coding mistakes. Merge with project-specific instructions as needed.

**Tradeoff:** These guidelines bias toward caution over speed. For trivial tasks, use judgment.

### 1. Think Before Coding

**Don't assume. Don't hide confusion. Surface tradeoffs.**

Before implementing:

- State your assumptions explicitly. If uncertain, ask.
- If multiple interpretations exist, present them - don't pick silently.
- If a simpler approach exists, say so. Push back when warranted.
- If something is unclear, stop. Name what's confusing. Ask.

### 2. Simplicity First

**Minimum code that solves the problem. Nothing speculative.**

- No features beyond what was asked.
- No abstractions for single-use code.
- No "flexibility" or "configurability" that wasn't requested.
- No error handling for impossible scenarios.
- If you write 200 lines and it could be 50, rewrite it.

Ask yourself: "Would a senior engineer say this is overcomplicated?" If yes, simplify.

### 3. Surgical Changes

**Touch only what you must. Clean up only your own mess.**

When editing existing code:

- Don't "improve" adjacent code, comments, or formatting.
- Don't refactor things that aren't broken.
- Match existing style, even if you'd do it differently.
- If you notice unrelated dead code, mention it - don't delete it.

When your changes create orphans:

- Remove imports/variables/functions that YOUR changes made unused.
- Don't remove pre-existing dead code unless asked.

The test: Every changed line should trace directly to the user's request.

### 4. Goal-Driven Execution

**Define success criteria. Loop until verified.**

Transform tasks into verifiable goals:

- "Add validation" → "Write tests for invalid inputs, then make them pass"
- "Fix the bug" → "Write a test that reproduces it, then make it pass"
- "Refactor X" → "Ensure tests pass before and after"

For multi-step tasks, state a brief plan:

```
1. [Step] → verify: [check]
2. [Step] → verify: [check]
3. [Step] → verify: [check]
```

Strong success criteria let you loop independently. Weak criteria ("make it work") require constant clarification.

---

**These guidelines are working if:** fewer unnecessary changes in diffs, fewer rewrites due to overcomplication, and clarifying questions come before implementation rather than after mistakes.

# Repository Guidelines

- `another-git-ui` is a lightweight native macOS app that reuses the GitHub CLI (`gh`) login to show the user's GitHub work (review inbox, PR review, checks, notifications) and local git history (commit graph, file/line history, blame). Think GitLens, but outside the editor.
- Stack: Swift 6 language mode (Swift 6.4, Xcode 27.2), SwiftUI with AppKit where needed, macOS 26.0+, App Sandbox OFF + Hardened Runtime ON.
- Distribution: public GitHub Releases (CR-14). Each release attaches the universal app, signed ad hoc with the Hardened Runtime and zipped, since there's no Apple Developer Program: no App Store, Developer ID or notarization (skill `macos-release`). The repo is open source (MIT), so others can also build from source.
- Design: Claude-style content on Apple Liquid Glass chrome, per `.agents/plans/change-request/cr-01-claude-liquid-glass-design.md`. Views use the `AppUI` `Theme` tokens, never raw colors (skill `swift-app-conventions`).
- Scope and order of work live in `.agents/plans/roll-out-<n>/`: `00-overview.md`, then its milestones (roll-out 1 is `01-…` to `06-…`), amended by change requests in `.agents/plans/change-request/cr-*.md`; bugs get a plan in `.agents/plans/bug-fix/bf-*.md` before their fix. Every request from the owner gets its plan first, a change request or a bug-fix plan merged in its own `docs:` PR, and a follow-up amends that plan before the work changes. Do one milestone at a time and tick a checkbox only after its verify step passes. Never invent scope; if a plan is unclear, ask the user.
- Plans (`.agents/plans/`) and skills (`.agents/skills/`) are shared and committed. Per-agent ledgers (`.agents/<agent_name>/`) are local only (gitignored). When you verify a durable fact or fix a recurring mistake, update the matching skill in a line or two. AGENTS.md itself changes rarely, in batches.

## Architecture rules

- `gh` is used ONLY to list accounts (`gh auth status --json hosts`), read tokens (`gh auth token -h <host> -u <login>`) and, when the user opts in, switch its active account (below). All GitHub traffic goes through our own URLSession client, never `gh api`. Skills: `gh-auth`, `github-api`.
- Tokens stay in memory. Never log or persist them, never write them to disk or caches, and never put them in URLs, command-line arguments or test fixtures.
- The app never changes the user's global state: no `gh auth login|logout|refresh|setup-git`, no `git config --global`, no writes under `~/.config/gh`. Accounts are selected inside the app. The one exception is `gh auth switch --hostname <host> --user <login>`, run only when the user turns on Settings ▸ Accounts ▸ "Also switch gh's active account" (off by default, CR-04).
- Local git always runs as `git -C <path>` with machine-readable output (skill `git-cli`). Commands that write to a user's repo (fetch, checkout, worktree add, commit-graph write) run only after an explicit user action.
- Add a third-party dependency only when a plan names it (swift-subprocess, STTextView, SwiftTreeSitter, GRDB), and pin exact versions.
- Layout (created in M0):
  - `project.yml`: XcodeGen spec. The `.xcodeproj` is generated and gitignored.
  - `App/`: thin app target (`@main`, scenes, composition root, assets, entitlements).
  - `Packages/AnotherGitUIKit/`: local SwiftPM package with modules `Shell`, `GHAuth`, `Diff`, `Highlight`, `GitHubAPI`, `GitEngine`, `Summaries`, `Workflows`, `AppState`, `AppUI` and their tests. Module boundaries: skill `swift-app-conventions`.

## Build, test, verify

- `xcode-select` points at Xcode 27.2 (`/Applications/Xcode.app`), and XcodeGen is installed. If a tool reports the Command Line Tools instead, export `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.
- Run, in order:
  1. `xcodegen generate`
  2. `swift test --package-path Packages/AnotherGitUIKit`
  3. `xcodebuild -project AnotherGitUI.xcodeproj -scheme AnotherGitUI -destination 'platform=macOS' -derivedDataPath .build/xcode build test`

  Details: skill `xcode-build-test`.
- "Done" requires both:
  - The build and tests pass with zero warnings in our code.
  - The behaviour was seen in a real run: the launched app and its unified log, a rendered snapshot PNG, or a live smoke test against GitHub.

  Report that evidence (command and key output), not a hypothesis.

## Git and GitHub

- Remote `origin` is `git@me-github:quangdvn/another-git-ui.git` (SSH alias `me-github` = the owner's personal key). The commit identity is set in the repo-local git config; never change it.
- The GitHub repo uses the SHA-256 object format, and a plain `git clone` picks that up automatically. Never re-create the local repo as SHA-1: pushes would fail with "the receiving end does not support this repository's hash algorithm".
- NEVER add `Co-authored-by:` trailers (Copilot or any other agent) to commits.
- `gh` on this machine has several accounts, and the active one may not be the owner. Run `gh` for this repo as `quangdvn` without switching: `GH_TOKEN="$(gh auth token -h github.com -u quangdvn)" gh <command>`. `gh auth switch` would change the account for every other terminal and agent session.
- Use one branch per milestone, feature or fix (`feat/<topic>`, `fix/<topic>`, `docs/<topic>`) and open a PR to `main`. Push to `main` directly only when the user asks.
- Merge PRs only by squash, never with a merge commit or a rebase. Once its verification passes, run `gh pr merge <n> --squash --delete-branch --match-head-commit <full sha>` as `quangdvn`, so only the verified commit merges (a short SHA fails with "Could not coerce"). The branch must then be gone everywhere, or it piles up in the app's commit graph:
  - on GitHub: `--delete-branch` does it;
  - locally: `git branch -D <branch>` if it's still there;
  - its remote-tracking ref: `git fetch --prune`.
- A PR stacked on another: retarget it to `main` (`gh pr edit <n> --base main`) before squash-merging the one below with `--delete-branch`, or GitHub closes it. Then `git rebase --onto origin/main <old base commit> <branch>` and force-push it.
- Local helper branches, such as an integration build, are never pushed, and are deleted when the work is done.
- Commit subjects follow Conventional Commits (`feat:`, `fix:`, `chore:`, `docs:`, `test:`, `refactor:`).
- Write commit messages and PR bodies to a file in `$TMPDIR` (`git commit -F`, `gh pr create --body-file`): macOS's bash 3.2 breaks on an apostrophe in a heredoc inside `$(…)`.
- Run write-path smoke tests (comments, reviews, merges) only on repos owned by `quangdvn`, e.g. a throwaway PR in this repo. Never write to other users' or organizations' repos without explicit approval.
- This repository is PUBLIC: no secrets, tokens, work account or org names, or other private details in committed files. The app shows the owner's other accounts, work repositories and other people's pull requests, so never copy names from a real run (screenshots, accessibility trees, logs) into commits, PRs, plans, tests or release notes. Scan each staged diff for private names before committing; keep that word list in your local ledger, not in the repo.
