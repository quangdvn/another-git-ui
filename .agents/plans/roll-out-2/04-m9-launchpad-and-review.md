# M9: Up Next, and review at AI scale (DRAFT)

Goal: show every pull request the owner is part of, ranked by what's blocking someone, and make big and agent-made PRs quicker to review in the app than on github.com. The person decides; the app ranks, explains and orders the work.
Branches: `feat/up-next`, `feat/agent-aware-inbox`, `feat/since-last-review`, `feat/risk-order`, `feat/bot-threads`, `feat/file-explain`. Skills: `github-api`, `swift-app-conventions`.

## Why now

- **Ranking, not a feed.** GitLens's Launchpad lists PRs "ordered by what's actually blocking someone" ([README](https://github.com/gitkraken/vscode-gitlens#readme), 2026-12-03).
  - The app's inbox has four sections sorted by update time.
  - Its query has `reviewDecision`, but not `mergeStateStatus` or the viewer's last review (`Inbox.swift`). Both exist in the schema (`mergeStateStatus`, `reviews(author:)`, checked 2026-12-03).
- **Review is the bottleneck.**
  - LeadDev 2026: 45% of engineers name review as their top bottleneck.
  - LinearB (8.1M PRs): AI-assisted PRs are 408 lines vs 157 (P75), and agentic PRs wait 17.6 h vs 3.4 h for pickup ([benchmarks](https://linearb.io/library/engineering-benchmarks-and-research)).
  - Octoverse 2026: more than 40% of PRs start with an agent ([Octoverse](https://github.blog/news-insights/octoverse/octoverse-commits-pushes-reach-new-highs-in-2026-as-developers-build-with-agents/)).
- **Trust needs verification.** Stack Overflow 2026: 48% trust AI output only "when I can easily verify", and 93% want source attribution ([survey](https://survey.stackoverflow.co/2026/ai)).
- **Bot reviews add noise.** In a study of 54,791 agent review comments, the unresolved ones were mostly wrong or intentional; inline suggestions were what people acted on. GitHub marks Copilot's comments and their severity (`isCopilotCodeReview`, `copilotCodeReviewSeverity`).
- **Rivals.** GitKraken moved PR review to the browser (12.3), Tower's review hasn't shipped, and Nori's reviews are per repository. An account-wide native review is rare.

## Steps

1. [ ] Up Next: a section at the top of the inbox that ranks every open PR the viewer is part of, per account, into groups:
   - **Ready to merge:** the viewer's, approved, checks passing, mergeable;
   - **Blocked:** the viewer's, with failing checks, conflicts, a branch behind its base, or changes requested. Each says why.
   - **Needs your review:** review requested from the viewer or their team, including re-review after new commits, oldest request first;
   - **Replies for you:** PRs with unread notifications that mention the viewer or answer their comments;
   - **Waiting for reviewers:** the viewer's, with no decision yet;
   - **Drafts.**

   Pin and snooze (until a date, or the PR's next push) are kept locally. The inbox query gains `mergeStateStatus` and the viewer's last review; its rate-limit cost is measured before and after.
   → verify: ranking tests from fixtures, one per group and edge case; snapshots, light and dark; a real run on the owner's accounts
2. [ ] Agent-aware inbox: PRs by agents get a badge, from a `Bot` author type or a known agent login. A filter chip shows only them, with a count of those waiting longer than a day.
   → verify: a decoding test with a bot author; a snapshot with the badge
3. [ ] "Since my last review": the diff from the viewer's last review's commit to the head (REST `compare`), with a switch between "All changes" and "Since my review".
   - Viewed marks carry over for files unchanged since.
   → verify: tests with a two-review history; live on a throwaway PR in this repo
4. [ ] Risk-ordered files. A "Review order" sort puts generated files and lockfiles last (`.gitattributes` `linguist-generated`, known names), then tests, and the rest by churn and size. Each file gets a short reason, such as "lockfile", "generated" or "touched by 3 open PRs".
   → verify: ordering tests; a snapshot
5. [ ] Bot-thread triage.
   - Review threads are grouped by author: people, Copilot, other bots. Resolved and outdated bot threads collapse, and Copilot's severity shows.
   - "Apply suggestions" commits the selected suggestions to the PR's branch in one commit. GitHub has no API to apply a suggestion, so the app writes the files with `createCommitOnBranch`, guarded by `expectedHeadOid`.
   → verify: grouping tests; applying on a throwaway PR in this repo, then checking the commit's diff
6. [ ] Better Explain (QA F22: weak summaries on real PRs).
   - On-device, each changed file gets a one-sentence summary (what, why, risk), and the PR's summary is built from those. The work is split to fit the model's context, read at run time (`contextSize`).
   - Code never leaves the Mac. The work is cancellable, shows progress, and is cached per head SHA.
   - The new prompts are judged against the old ones on the same PRs before they replace them.
   → verify: summarizer tests with a fake model; the old and new summaries of 3 real PRs, side by side; the time for a 20-file PR logged

## Done when

- The owner opens the app and sees, in order, what they can merge, what's blocked and why, and whose review they're holding up.
- On a 50-file agent PR, they see what changed since their last review, read files in risk order with a reason each, and dismiss bot noise, without leaving the app.

## Open questions

- Which logins count as agents besides `Bot` authors (Copilot, Claude, Codex, Devin…)? Should the list be a setting?
- Should per-file explanations run when a PR opens, or only on request? On-device runs take tens of seconds.
