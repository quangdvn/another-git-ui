# M12: worktrees and agents (DRAFT)

Goal: be the neutral place to see and land the work of parallel agents. Every worktree shows its state, the PR and checks behind it, and whether an agent works in it; blame shows who wrote each line. The app watches and hands off; it never runs an agent itself.
Branches: `feat/worktree-anywhere`, `feat/worktree-state`, `feat/agent-tasks`, `feat/agent-handoff`, `feat/agent-presence`, `feat/provenance-blame`. Skills: `git-cli`, `github-api`. Builds on M7's working changes and M8's Worktrees tab.

## Why now

- **Parallel agents in worktrees are mainstream.**
  - Conductor raised $22M. The Codex and GitHub Copilot apps run agent sessions per branch, and cmux and vibe-kanban have about 29k stars each.
  - VS Code 1.107 and JetBrains 2026.1 made worktrees first-class.
  - GitLens creates worktrees from a branch, a commit or a PR, opens a terminal in one, and shows agent sessions in the graph ([README](https://github.com/gitkraken/vscode-gitlens#readme), 2026-12-03).
- **The pain is landing and trust, not starting.** Users ask "how is this different from Conductor, Vibe Kanban…?". The open complaints are about forced worktrees and `refs/agents/` clutter (claude-code #12513, GitLens #5929).
- **The app today.** It makes worktrees for PRs only, and lists only its own (`Worktrees.swift`).
- **APIs.** `GET /agents/tasks` returned 200 with a gh token (a preview, gated by Copilot plan; [docs](https://docs.github.com/rest/agent-tasks/agent-tasks)). `enablePullRequestAgentMerge` is in the GraphQL schema. Claude and Codex can be assigned on GitHub ([2026-02-04](https://github.blog/changelog/2026-02-04-claude-and-codex-are-now-available-in-public-preview-on-github/)).
- **Attribution.** 93% of developers want source attribution (Stack Overflow 2026). v0.1 already shows the PR behind each line.

## Steps

1. [ ] Worktrees from anywhere: "New Worktree…" from a branch, a commit or a PR, in the graph's menus and the Worktrees tab (`git worktree add`, with a new branch or detached). It goes in the app's worktree folder, or a chosen one. When git refuses, for example for a branch checked out elsewhere, its message shows.
   → verify: GitEngine fixtures for each source and for a refusal; a real run
2. [ ] Every worktree's state. The Worktrees tab (M8) adds, for each worktree:
   - dirty or clean, ahead/behind, its PR's state, checks and review, the age of its last commit;
   - in the graph, a pill on the commit it has checked out, and its own working-changes row when dirty (M7 step 4);
   - Open in Terminal (no permission needed to open it at the folder), Finder or the editor;
   - Remove: one confirmation for a clean worktree. A dirty one, or one the app didn't make, needs a second confirmation that lists what would be lost.
   → verify: a fixture with three worktrees, one dirty; snapshots; on a repository with 10 worktrees, the tab's load measured
3. [ ] Cloud agent tasks. When the host has them (`HostFeatures.agentTasks`, M6), list the viewer's tasks (state, repository, PR) and badge their PRs in the inbox. Agent Merge can be turned on or off per PR when allowed.
   → verify: decoding tests; a live, read-only list
4. [ ] Hand-offs to a local agent CLI (`claude`, `codex`, `copilot`, chosen in Settings).
   - "Fix with…" turns a PR's unresolved threads and failed check logs into a prompt. "Review with…" turns a branch's or PR's diff against its base into a review prompt.
   - The prompt file is written to the app's support folder, never into the worktree, and marks PR text as untrusted input.
   - Terminal opens in the worktree, and the command that starts the CLI with that prompt is copied, ready to paste. The app never runs it; typing it into Terminal would need Automation or Accessibility permission.
   → verify: prompt builder tests; a real run where Terminal opens in the right folder and the pasted command starts the agent
5. [ ] (Could) Agent presence. A worktree gets a badge while a known agent CLI runs in it, found from the working folders of the user's own processes. No transcripts or logs are read. It needs the owner's yes (overview decision 5).
   → verify: a test with a fake process list; a real run with `claude` started in a worktree
6. [ ] Provenance in blame. Lines whose commit or PR came from an agent are marked: a bot author, a `Co-authored-by` trailer naming an agent, or an `agent/`, `copilot/`, `claude/` or `codex/` branch prefix. The hover says "agent via #PR", and each file shows its share of agent-written lines.
   → verify: tests with trailer and bot fixtures; a snapshot

## Done when

- The owner sees every worktree across linked repositories, with its state, its PR and any agent working in it, and which lines agents wrote.
- Handing review feedback to a local agent takes one click and one paste, and the app never runs a command on its own.

## Open questions

- May the app ever run the agent command itself, or only prepare it (overview decision 5)?
- Which agent signals count for provenance on the owner's repositories? Agents use different trailers.
