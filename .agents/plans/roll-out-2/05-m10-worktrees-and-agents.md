# M10: worktrees and agents (DRAFT)

Goal: be the neutral place to see and land the work of parallel agents: every worktree with its state, the PR and checks behind it, the agent working in it, and who wrote each line. The app watches and hands off; it doesn't run agents itself.
Branches: `feat/worktree-dashboard`, `feat/agent-tasks`, `feat/local-agent-handoff`, `feat/provenance-blame`. Skills: `git-cli`, `github-api`.

## Why now

- **Parallel agents in worktrees are mainstream.** Conductor raised $22M. Codex and the GitHub Copilot app run agent sessions per branch, cmux and vibe-kanban each have about 29k stars, and GitKraken shipped an Agent Sessions panel. VS Code 1.107 and JetBrains 2026.1 made worktrees first-class.
- **The pain is landing and trust, not starting.** Users ask "how is this different from Conductor, Vibe Kanban…?". The open complaints are about forced worktrees and `refs/agents/` clutter (claude-code #12513, GitLens #5929).
- **APIs.** `GET /agents/tasks` returned 200 with a gh token (preview and Copilot-plan gated; [docs](https://docs.github.com/rest/agent-tasks/agent-tasks)). `enablePullRequestAgentMerge` is in the GraphQL schema. Claude and Codex can be assigned on GitHub ([2026-02-04](https://github.blog/changelog/2026-02-04-claude-and-codex-are-now-available-in-public-preview-on-github/)).
- **Attribution.** 93% of developers want source attribution (SO 2026). v0.1 already has blame with the PR behind each line.

## Steps

1. [ ] Worktree dashboard for each linked repository, plus "All worktrees" in the sidebar.
   - Each worktree: branch, dirty or clean, ahead/behind, its PR (state, checks, review), last commit age.
   - Actions: open in Finder or Terminal, remove (with confirmation; only ones the app made, or after a second confirmation).
   → verify: GitEngine fixture with three worktrees; snapshot; real run with PR worktrees
2. [ ] Agent tasks: when `HostFeatures.agentTasks` exists, list the viewer's cloud agent tasks (state, repo, PR), and badge their PRs in the inbox. Agent Merge on or off per PR when allowed.
   → verify: decoding tests; live read-only list
3. [ ] Hand off to a local agent from a PR worktree. "Fix with…" turns unresolved threads into a prompt file in the worktree and opens Terminal there with the chosen CLI's command (`claude`, `codex`, `copilot`) ready, but not run.
   - The prompt marks PR text as untrusted input.
   → verify: prompt builder tests; real run opens Terminal with the command typed and not executed
4. [ ] Provenance in blame: mark lines whose commit or PR came from an agent (bot author, `Co-authored-by` trailers naming an agent, `agent/`, `copilot/` or `claude/` branch prefixes), with "agent via #PR" in the hover. A per-file share of agent-written lines.
   → verify: tests with trailer and bot fixtures; snapshot

## Done when

The owner can see all worktrees across linked repositories, which agent or PR each belongs to, and which lines agents wrote. Starting a local agent on review feedback takes one click and never runs anything without confirmation.

## Open questions

- May the app run the agent command itself (open question 3 in the overview), or only prepare it?
- Which agent signals should count for provenance on this owner's repositories? Agents may use different trailers.
