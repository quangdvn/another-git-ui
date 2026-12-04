# Roll-out 2: overview

Drafted on 2026-12-02 from three research passes. Revised on 2026-12-03, after v0.2.0 shipped, using a comparison with GitLens's current feature list.

**Approved by the owner on 2026-12-03:** "Please execute from M6 >> M13, let M14 stay as-is, perhaps I could change my mind, after several versions later." So M6 to M13 are in scope, in that order, and M14 is parked. The decisions at the end record what that settled.

- Each milestone gets one branch per feature, as in roll-out 1: plan, pull request, tests, a real run, a code review (each finding fixed with a test that fails without the fix), the plan ticked, a squash merge.
- Bug fixes and change requests found along the way go to `../bug-fix/` and `../change-request/`.

## Status (2026-12-05, for whoever resumes)

- **Released:** v0.3.0 (M6, with BF-19), v0.4.0 (CR-20), v0.5.0 (M7), v0.6.0 (M8), v0.7.0 (M9, with BF-22).
- **M9 is done:** steps 1–6 are merged and ticked. Step 6 (#146) is the file-by-file Explain; its build log in `04-m9…md` has the old-beside-new timings.
- **Next:** M10, stacked pull requests (`05-m10-stacked-pull-requests.md`), then M11 → M13 with one release each (skill `macos-release`). M14 stays parked. Wait for the owner's go-ahead before starting.
- **Nothing in flight:** no open PRs, branches or worktrees, and no open bug fixes.
- **To resume:** read `AGENTS.md`, this file, the next step's plan and the skills it names, then follow the loop above.
- **Open with the owner:** the MIT license and the name "Another Git UI" (defaults from M0, never confirmed); remembering each repository's tab across launches (noticed in M8, not planned).

## Where v0.2 stands

- **v0.1.0 (roll-out 1, 2026-12-02):**
  - an inbox across gh accounts and hosts;
  - native PR review: threads, suggestions, checks, logs, merge;
  - the commit graph, file and line history, blame with the PR behind each line, Compare;
  - PR worktrees, ⌘K, deep links, on-device Explain.
- **v0.2.0 (2026-12-03, the first public release with the app attached):**
  - sidebar: repositories grouped by account, pins, drag and drop, a loading row at launch;
  - repositories: switch branches from the header, the branch's PR or "Create Pull Request…", close either pane;
  - everywhere: reopen where you left off, light or dark, a walkthrough, profile pictures, quicker tooltips;
  - the app icon, and fixes BF-01 to BF-18.
- **Still mostly read-only.** Besides PR review and merging, the app writes only after a click: switching branches, PR worktrees, `commit-graph write`. Roll-out 1's non-goals were staging, committing and rebasing.

## The idea

GitLens promises to "understand any line of code, keep every branch, worktree, and coding agent in view, and ship cleaner history". This app does that outside the editor, for free, with the accounts gh already has. Roll-out 2 has three themes:

1. **The whole repository at a glance** (M7, M8). The commit graph becomes the hub: where you are, what's unpushed, what's uncommitted. Search speaks git, and every branch, tag, stash, worktree and contributor is one tab away.
2. **Keep pull requests moving** (M9 to M11). A ranking of what's blocking whom, review built for large and agent-made PRs, GitHub's stacks, and opening and landing PRs in the app.
3. **Work alongside agents** (M12, M13). Every worktree in view, hand-offs to the owner's coding agents, and a read-only MCP server.

M6 keeps the app working as GitHub changes underneath it, and makes releases routine. M14, local writes, waits for the owner's go-ahead.

**Roll-out 2 is done when:**
- GitLens's graph essentials work outside the editor;
- a PR's round trip, opened, ranked, reviewed, stacked and landed, happens in the app;
- the owner and their agents look at the same work.

## Compared with GitLens (2026-12-03)

GitLens's README, checked against this app's code and plans:

- **Out of scope:** the editor features (inline and status-bar blame, hovers, CodeLens, file annotations). The app isn't an editor, so M8 gives editors deep links into the app instead.
- **Ours, not copied:** GitLens's feature names. The app uses its own (Up Next rather than Launchpad).

| GitLens | The app today | Roll-out 2 |
|---|---|---|
| Graph rows show ahead/behind, unpushed and unpulled. Jump to HEAD, upstream or merge target. Focus the graph on a branch | Ahead/behind only in Compare. The graph opens at the newest commit, not HEAD (QA F16) | M7 |
| A working-changes row per worktree | Uncommitted changes show nowhere (QA F17) | M7, read-only; M12 per worktree |
| Autolinks for issues and references, with hover details, and custom autolinks | None | M7 |
| Search that speaks git (`message:`, `author:`, `file:`, `change:`, or plain words) | ⌘K finds PRs, repositories and commands only | M8 |
| Side views: Branches, Remotes, Tags, Stashes, Contributors, Worktrees, Search & Compare | Branches in the header menu, and the app's own PR worktrees | M8 |
| Visual History, a file's or repository's timeline | None | M8 (Could) |
| Explain a stash, a branch or working changes. Generate Changelog | Explain on PRs and commits | M7, M8 |
| Launchpad: every PR you're involved in, ordered by what's blocking someone | Four inbox sections, sorted by update time | M9 ranks them; M11 says what blocks a PR and offers the fix |
| Stacked PRs: grouped, each layer's position on its ref pills, stack-aware merge | None | M10 |
| Create a PR, with an AI-drafted description | "Create Pull Request…" opens GitHub's page (CR-13) | M11, drafted on-device |
| Worktrees from a branch, a commit or a PR. A terminal in one | PR worktrees only | M12 |
| Agent sessions in the graph, Start Work with Agent, Agent Kanban, terminal links | None | M12 covers worktrees, cloud tasks and hand-offs; the rest is Later |
| GitKraken MCP server | None | M13, read-only |
| Stage, commit, stash, push, pull, cherry-pick or revert from a row | None (a roll-out 1 non-goal) | M14, if the owner says go |
| Interactive Rebase Editor, Automatic Rebase, Compose Commits; AI commit messages | None | Later; commit messages in M14 |
| Files and Commits Treemaps | None | Later |
| Cloud Patches, Cloud Workspaces | None | Won't build: they need a hosted service |

**Where the app is ahead, and stays ahead:**
- it's native and standalone, with a menu-bar inbox, notifications and a global hotkey;
- it uses gh's own accounts, several at once and per repository, with no account of ours;
- it shows blame with the PR behind each line;
- it's free on every repository, with no account. In GitLens, the graph, worktrees, Visual History, Launchpad, agent sessions and every AI feature are Pro on private repositories, and the graph needs a GitKraken account even on public ones (README, 2026-12-03).

## Why now: what changed in 2026

| Signal | Evidence | What it means for us |
|---|---|---|
| GitLens leads with the graph | Its README opens with the Commit Graph as the hub: state on every row, search, side views (2026-12-03) | The graph hub and browsing (M7, M8) |
| Review is the bottleneck | LeadDev 2026: 45% name review their top bottleneck. LinearB: AI-assisted PRs are 408 vs 157 lines (P75), and agentic PRs wait 17.6 h vs 3.4 h for pickup. Octoverse 2026: more than 40% of PRs start with an agent | Rank and review big and agent-made PRs (M9) |
| Stacks went mainstream | GitHub stacked PRs are GA, with 264k+ preview users. The launch thread on HN reached 783 points. Cursor bought Graphite | Read stacks, then land them (M10) |
| Landing is fragile | The merge-queue incident of 2026-04-23. The async merge API is GA ([2026-10-01](https://github.blog/changelog/2026-10-01-github-async-merge-api-generally-available/)) | A cockpit for getting PRs ready and merged (M11) |
| Parallel agents in worktrees | Conductor, the Codex and Copilot apps; cmux and vibe-kanban at about 29k stars each; GitLens agent sessions | A neutral view of all worktrees and agents, not another runner (M12) |
| Agents speak MCP | Claude Code, Codex, Copilot and Cursor support MCP. The spec of 2026-07-28 is stateless. GitLens ships one | A read-only local MCP server (M13) works in ad-hoc builds |
| Git GUI basics | Line staging and undo are the top requests. Commit+, Nori and Ramo sell undo journals | Working changes read-only first (M7). Undoable writes, if the owner approves (M14) |
| Trust | Stack Overflow 2026: only 48% trust AI "when I can easily verify", and 93% want source attribution | AI explains and the human decides; on-device first |

Vendor numbers (LinearB, Faros, Sonar) are directional. The research notes behind them are listed under References.

## Constraints carried over

- **Accounts and tokens.** gh is used only to list accounts and read tokens, plus CR-04's opt-in `gh auth switch`. Tokens stay in memory, and all GitHub traffic goes through the app's own client.
- **Ad-hoc builds and public releases.** Releases attach the ad-hoc signed app (CR-14), so no feature may need a team-signed build. That rules out App Intents actions, widgets, Control Center controls, App Groups and Private Cloud Compute (see Later).
- **Writes.** They run only after an explicit click, on the user's own repositories and PRs. The app never changes global git or gh state, except CR-04's opt-in. Roll-out 1's non-goal (staging, committing, rebasing) holds unless the owner approves M14.
- **Reads.** Every git read runs with `GIT_OPTIONAL_LOCKS=0`, so the app never takes `index.lock`, even while showing working changes (skill `git-cli`).
- **Design.** CR-01 (Claude content on Liquid Glass) applies to every new screen, with light and dark snapshots.
- **Process.**
  - A plan merges before its code.
  - Each feature ends with a real run of the installed app.
  - Docs-only pull requests skip CI (CR-19).

## Milestones (proposed order)

| # | File | Theme | Effort | Priority |
|---|---|---|---|---|
| M6 | `01-m6-platform-upkeep.md` | Keep working as GitHub changes: expiring tokens, per-host features, async merge, test hygiene, a release workflow, an update notice | S–M | Must |
| CR-20 | `../change-request/cr-20-actions-runs.md` | Actions runs in the app: the job graph from `needs:`, live state, each job's steps and log (added by the owner on 2026-12-03) | M | Must |
| M7 | `02-m7-commit-graph-hub.md` | The graph as the hub: open at HEAD and jump, ahead/behind and unpushed marks, focus on a branch, working changes (read-only), autolinks | M–L | Must |
| M8 | `03-m8-find-and-browse.md` | History search, ⌘K for git, repository tabs (branches, tags, stashes, worktrees, contributors), branch clean-up, release notes, editor links, Timeline | M–L | Must |
| M9 | `04-m9-launchpad-and-review.md` | Up Next ranking, agent-aware inbox, "since my last review", risk-ordered files, bot-thread triage, better Explain | M–L | Must |
| M10 | `05-m10-stacked-pull-requests.md` | Stacks in the inbox, the PR and the graph; layer diffs; land a stack | M | Should |
| M11 | `06-m11-land-and-ci-cockpit.md` | Open a PR in the app, merge readiness, merge queue, CI actions, deployment approvals, conflict preview, notification triage, merge options | M | Should |
| M12 | `07-m12-worktrees-and-agents.md` | Worktrees from any branch, commit or PR, all worktrees in view, cloud agent tasks, hand-offs to a local agent, provenance blame | M–L | Should |
| M13 | `08-m13-mcp-server.md` | Read-only local MCP server | M | Should |
| M14 | `09-m14-safe-local-writes.md` | Stage, commit, stash, branch and tag, cherry-pick and revert, fetch, pull, push, each undoable | L | Could, with the owner's go-ahead |

**Path:** M6 → CR-20 → M7 → M8 → M9 → M10 → M11 → M12 → M13. M14 waits for the owner (decision 2).

Each milestone ends with a public release with the app attached: v0.3.0 after M6 (with BF-19), v0.4.0 after CR-20, v0.5.0 after M7, and so on to v0.11.0 after M13.

## From the roll-out 1 QA run

A hands-on run of every roll-out 1 feature (2026-12-02) found bugs, which roll-out 1 fixed (BF-10 to BF-15), and these wishes:

| Finding | What the run showed | Where |
|---|---|---|
| F16 | The graph opens at the newest commit of any branch, often `origin/main`, not HEAD. Java files get no syntax colors. A commit's detail took 4.4 s the first time it opened | M7 step 1 (HEAD); M6 step 6 (Java, the first detail) |
| F17 | Uncommitted changes show nowhere | M7 step 4 (read-only); M14 step 3 (staging) |
| F19 | A long history only pages forward: there's no jump to a SHA or a date | M7 step 1 |
| F20 | Merging can't edit the squash commit's message, or delete the branch afterwards | M11 step 8 |
| F22 | Explain's summaries were weak on real PRs | M9 step 6 |
| F24 | ⌘K's fuzzy matching is too loose | M8 step 2 |

Already shipped from the 2026-12-02 drafts:
- switching branches from the header (CR-09);
- named test defaults suites (#59);
- a REST version per host: GHES gets 2022-11-28, the others 2026-03-10 (`GitHubHost`).

## Later / parked

- **Insight:** Files and Commits Treemaps.
- **Agents:**
  - Agent Kanban, and session state read from the agents' own logs;
  - terminal links;
  - copying working changes between worktrees.
- **Issues:** an issues inbox, and starting work from an issue (the weakest evidence in the research).
- **Live updates through GitHub Event Streams:** preview with a waitlist, github.com only. Replace polling once it's GA.
- **Team-signed extras:** Spotlight and Siri actions that run, widgets, Control Center controls. The first step costs little: document `DEVELOPMENT_TEAM` in `Local.xcconfig`, and test with a free Personal Team.
- **Rewriting history:** an interactive rebase editor, compose and recompose, a conflict resolver, jj support. The demand exists, but the tools are crowded and the work is heavy.
- **Other forges** (GitLab through glab, and others). The app is built on gh. Custom autolinks (M7) cover tracker references such as Jira keys.

## What we won't build

- accounts or sign-in of our own, telemetry, cloud sync or sharing (Cloud Patches, Workspaces), paid tiers;
- our own agent runner, or vendor agent SDKs;
- an editor extension: M8's deep links let editors open the app instead;
- an Electron or web UI.

## Risks

- **GitHub keeps moving.** Stacks on GHES are still "upcoming", agent tasks are a plan-gated preview, and Event Streams is a preview. Mitigation: per-host feature detection (M6); hide what a host lacks.
- **Expiring gh tokens become the default.** Mitigation: re-read the token on a 401 (already done), and never hold it longer than it lives (M6).
- **Big repositories.** Row marks, search, contributors and working changes must stay fast on git/git (86k commits). Mitigation: each step measures there before it ships, and reads never take a lock.
- **Untrusted text reaches agents.** PR and issue text can carry prompt injection (the 2025 GitHub MCP leak). Mitigation: M13 is read-only, limited to linked repositories, and never returns tokens; hand-off prompts mark PR text as untrusted.
- **Scope creep into a full Git client.** Mitigation: M14 is gated, small and undoable, with no rebase or compose.
- **Rivals ship fast.** GitLens and GitKraken release monthly, and Nori is the closest native rival. Mitigation: stay where a native, free, multi-account app wins.

## Decisions (settled 2026-12-03)

The owner approved the plan and the order without answering each question, so the recommendations stand, except where the owner said otherwise.

1. **Order:** the graph and browsing first (M7, M8), then review (M9). The owner's "M6 >> M13" confirms it.
2. **M14, local writes:** parked by the owner, who may revisit it "after several versions". Roll-out 1's non-goal (staging, committing, rebasing) still holds.
3. **Repository layout (M8):** tabs on a repository's page (History, Branches, Tags, Stashes, Worktrees, Contributors).
4. **Stacks:** M10 stays after M9, in the owner's order.
5. **Agents (M12):**
   - The app never starts an agent CLI. It opens Terminal in the worktree and copies the command, ready to paste.
   - Agent presence (M12 step 5) stays a Could step. It reads only the working folders of the user's own processes, never transcripts.
6. **Releases:** one per milestone. A CI workflow builds a draft release from the tag (M6 step 7); an agent downloads that zip, runs it, and publishes the draft.
7. **Update notice (M6):** a check for a newer release once a day, on by default, with a switch in Settings.
8. **MCP (M13):** a stdio helper in the app bundle, with hand-written JSON-RPC and no new dependency.

## References

- **Research notes** (2026-12-02), kept with the agent session, not committed: Git clients and IDEs; PR-review tools and GitHub's direction; demand and the Apple platform.
- **GitLens:** [README](https://github.com/gitkraken/vscode-gitlens#readme) (checked 2026-12-03), [changelog](https://github.com/gitkraken/vscode-gitlens/blob/main/CHANGELOG.md).
- **GitHub changelog:**
  - [stacked PRs GA](https://github.blog/changelog/2026-10-06-stacked-pull-requests-generally-available/);
  - [async merge API GA](https://github.blog/changelog/2026-10-01-github-async-merge-api-generally-available/);
  - [notification reason priority](https://github.blog/changelog/2026-11-24-more-predictable-notifications-on-github-com/);
  - [expiring gh tokens](https://github.blog/changelog/2026-10-21-github-cli-opt-in-to-expiring-auto-refreshing-oauth-tokens/);
  - [Event Streams preview](https://github.blog/changelog/2026-11-17-github-event-streams-is-now-in-preview/).
- **Surveys:**
  - [Stack Overflow 2026 AI](https://survey.stackoverflow.co/2026/ai);
  - [Octoverse 2026](https://github.blog/news-insights/octoverse/octoverse-commits-pushes-reach-new-highs-in-2026-as-developers-build-with-agents/);
  - [LinearB benchmarks](https://linearb.io/library/engineering-benchmarks-and-research).
- **Rivals:** [Nori](https://meetnori.app/mac), [Commit+](https://commitplus.app/), [Tower release notes](https://www.git-tower.com/release-notes).
