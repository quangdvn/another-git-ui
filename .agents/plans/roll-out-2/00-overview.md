# Roll-out 2: overview (DRAFT for owner review)

Drafted on 2026-12-02 from three research passes (Git clients, PR-review tools and GitHub's direction, demand and Apple platform). **Nothing here is approved scope yet.**

- The owner picks or cuts milestones and answers the open questions at the end.
- Then each milestone gets one branch per feature, as in roll-out 1.
- Bug fixes and change requests found along the way go to `../bug-fix/` and `../change-request/`.

## Where v0.1 stands

- **What v0.1.0 does** (roll-out 1, M0–M5, released 2026-12-02):
  - an account-wide review inbox across gh accounts and hosts;
  - native PR review with threads, suggestions, checks, logs and merge;
  - the local commit graph, file and line history, blame with the PR behind each line, and compare;
  - PR check-out into worktrees;
  - ⌘K, deep links and on-device Explain.
- **Since then, GitHub has shipped much of v0.1's ground:**
  - the PR-dashboard inbox (GA 2026-07-09);
  - native stacked PRs (GA [2026-10-06](https://github.blog/changelog/2026-10-06-stacked-pull-requests-generally-available/));
  - a web ⌘K palette (GA 2026-12-01);
  - a new PR overview page ([preview 2026-11-05](https://github.blog/changelog/2026-11-05-new-pull-request-overview-page-in-public-preview/)).
- **We still have something others don't.** No competitor we checked combines:
  - a multi-account, multi-host inbox;
  - blame with the PR behind each line, plus `-L` line history;
  - on-device explanations;
  - a native app, free, with no account.

  Our closest rivals are Nori (native, `gh`-based, $20 Pro) and Commit+ (AGPL SwiftUI, Git-first, with undo).

## Why now: what changed in 2026

| Signal | Evidence | What it means for us |
|---|---|---|
| Review is the bottleneck | LeadDev 2026: 45% name review as their top bottleneck. LinearB: AI-assisted PRs are 408 vs 157 lines (P75), and agentic PRs wait 17.6 h vs 3.4 h for pickup. Octoverse 2026: more than 40% of PRs start with an agent | Make big and agent-made PRs reviewable (M7) |
| Stacks went mainstream | GitHub stacked PRs are GA, with 264k+ preview users; an HN thread at 783 points; Cursor bought Graphite | Read stacks first, then land them (M8) |
| Landing is fragile | The merge-queue incident of 2026-04-23; the async merge API is GA ([2026-10-01](https://github.blog/changelog/2026-10-01-github-async-merge-api-generally-available/)) | A cockpit for getting PRs ready and merged (M9) |
| Parallel agents in worktrees | Conductor, the Codex and Copilot apps; cmux and vibe-kanban at about 29k stars | A neutral view of all worktrees and agents, not another runner (M10) |
| Agents speak MCP | Claude Code, Codex, Copilot and Cursor all support MCP; the spec of 2026-07-28 is stateless | A read-only local MCP server (M11) works in ad-hoc builds |
| Git GUI basics | Line staging and undo are the top requests; Commit+, Nori and Ramo sell undo journals | A small set of writes, each one undoable (M12) |
| Trust | SO 2026: only 48% trust AI "when I can easily verify"; 93% want source attribution | Keep AI as the explainer and the human as the decider; on-device first |

Sources are in the research notes cited in each milestone. Vendor numbers (LinearB, Faros, Sonar) are directional.

## Constraints carried over

- **Accounts and tokens.** gh is used only to list accounts and read tokens, plus CR-04's opt-in `gh auth switch`. Tokens stay in memory. All GitHub traffic goes through our own client.
- **Ad-hoc, source-only builds.** So no feature may *need* a team-signed build:
  - App Intents actions, widgets, Control Center controls and App Groups need a Team ID;
  - Private Cloud Compute needs a managed entitlement.
  - Those stay parked (see "Later").
- **Writes.** They run only after an explicit user action, on the user's own repositories and pull requests. The app never changes global git or gh state, except CR-04's opt-in switch.
- **Design.** CR-01 (Claude content on Liquid Glass) applies to every new screen.

## Milestones (proposed order)

| # | File | Theme | Effort | Priority |
|---|---|---|---|---|
| M6 | `01-m6-platform-upkeep.md` | Keep working as GitHub changes: expiring tokens, per-host features, REST version, async merge, test hygiene | S | Must |
| M7 | `02-m7-review-at-ai-scale.md` | Agent-aware inbox, "since my last review", risk-ordered files, bot-thread triage, per-file explanations | M–L | Must |
| M8 | `03-m8-stacked-pull-requests.md` | Stack rail in inbox and PR, layer diffs, land a stack | M | Must |
| M9 | `04-m9-land-and-ci-cockpit.md` | Merge queue, rule explanations, re-run or cancel CI, deployment approvals, notification triage | M | Should |
| M10 | `05-m10-worktrees-and-agents.md` | All worktrees in one place, agent tasks, hand-off to a local agent, provenance blame | M–L | Should |
| M11 | `06-m11-mcp-server.md` | Read-only local MCP server over the same accounts and clones | M | Should |
| M12 | `07-m12-safe-local-writes.md` | Hunk and line staging, commit or amend, stash, branch, fetch, pull, push, undo journal | L | Could (owner call) |
| M13 | `08-m13-search-and-insight.md` | Commit search with content (pickaxe) and natural language, conflict prediction, branch hygiene | M | Could |

**Suggested path:** M6 → M7 → M8 → M9, then M10 or M11 depending on how much the owner works with agents, then M13 and M12. Each milestone ends with a public release on GitHub (v0.3, v0.4, …), with notes and the app attached, as CR-14 set up. v0.2.0 shipped roll-out 1's change requests and fixes.

## From the roll-out 1 QA run

A hands-on run of every roll-out 1 feature (2026-12-02) found bugs, fixed in roll-out 1 (BF-10 to BF-15), and these wishes, which belong here:

| Finding | What the run showed | Milestone |
|---|---|---|
| F16 | The graph opens at the newest commit of any branch, often `origin/main`, rather than at HEAD. Java files get no syntax colors. A commit's detail took 4.4 s the first time it opened | M13 step 4 (open at HEAD); M6 step 6 (Java, first detail) |
| F17 | Uncommitted changes show nowhere | M12 step 1 |
| F19 | A long history only pages forward: there's no jump to a SHA or a date | M13 step 4 |
| F20 | Merging can't edit the squash commit's message, or delete the branch afterwards | M9 step 6 |
| F22 | Explain's summaries were weak on real pull requests | M7 step 5 |
| F24 | ⌘K's fuzzy matching is too loose | M13 step 5 |

Roll-out 1 has since shipped two things these drafts list: switching branches from the header (CR-09, part of M12 step 3) and named test defaults suites (#59, part of M6 step 4).

## Later / parked

- **Team-signed extras:** Spotlight and Siri actions that run, widgets, Control Center controls, and an opt-in "team-signed build" profile.
  - The first step costs little: document `DEVELOPMENT_TEAM` in `Local.xcconfig` and test with a free Personal Team. The features themselves wait until the owner wants them.
- **Issues inbox and "start work from an issue":** the weakest evidence.
- **Live updates via GitHub Event Streams:** preview with a waitlist, github.com only. Replace polling once it's GA.
- **Rebase UI, conflict resolver, jj support.** The demand exists, but those tools are crowded and the work is heavy.

## What we won't build

Accounts or sign-in of our own, telemetry, cloud sync, paid tiers, our own agent runner, vendor agent SDKs, and an Electron or web UI.

## Risks

- **GitHub keeps moving.** Stacks on GHES are still "upcoming", agent tasks are preview and plan-gated, and Event Streams is preview. Mitigation: per-host feature detection (M6); hide what a host lacks.
- **Expiring gh tokens become the default.** Mitigation: re-read the token on 401 (we already do); never hold a token longer than a request needs (M6).
- **Untrusted text reaches agents.** PR and issue text can carry prompt injection (the 2025 GitHub MCP leak). Mitigation: M11 is read-only, limited to linked repositories, and never returns tokens.
- **Scope creep into a full Git client.** Mitigation: M12 stays small (no rebase or conflict UI), and every write is undoable.

## Open questions for the owner

1. **M12 local writes:** in roll-out 2, later, or never? It turns the app from read-mostly into a Git client.
2. **M11 MCP server:** a stdio helper inside the app bundle (recommended, no network listener) or a loopback server in the running app? Use the official MCP Swift SDK (a new dependency, pinned exact) or a small hand-written JSON-RPC layer?
3. **M10 hand-off to a local agent:** may the app start the user's own CLI agents (Claude Code, Codex, Copilot CLI) in a worktree? Or should it only open Terminal there with the command ready?
4. **Release cadence:** a release per milestone, or one at the end of roll-out 2?
5. **Order:** is review depth (M7) before stacks (M8) right for the owner's work?

## References

- Research notes (2026-12-02), kept with the agent session, not committed: Git clients and IDEs; PR-review tools and GitHub's direction; demand and the Apple platform.
- **GitHub changelog:**
  - [stacked PRs GA](https://github.blog/changelog/2026-10-06-stacked-pull-requests-generally-available/);
  - [async merge API GA](https://github.blog/changelog/2026-10-01-github-async-merge-api-generally-available/);
  - [notification reason priority](https://github.blog/changelog/2026-11-24-more-predictable-notifications-on-github-com/);
  - [expiring gh tokens](https://github.blog/changelog/2026-10-21-github-cli-opt-in-to-expiring-auto-refreshing-oauth-tokens/);
  - [Event Streams preview](https://github.blog/changelog/2026-11-17-github-event-streams-is-now-in-preview/);
  - [REST 2026-03-10 breaking changes](https://docs.github.com/en/rest/about-the-rest-api/breaking-changes?apiVersion=2026-03-10).
- **Surveys:**
  - [Stack Overflow 2026 AI](https://survey.stackoverflow.co/2026/ai);
  - [Octoverse 2026](https://github.blog/news-insights/octoverse/octoverse-commits-pushes-reach-new-highs-in-2026-as-developers-build-with-agents/);
  - [LinearB benchmarks](https://linearb.io/library/engineering-benchmarks-and-research).
- **Rivals:** [Nori](https://meetnori.app/mac), [Commit+](https://commitplus.app/), [GitLens changelog](https://github.com/gitkraken/vscode-gitlens/blob/main/CHANGELOG.md), [Tower release notes](https://www.git-tower.com/release-notes).
