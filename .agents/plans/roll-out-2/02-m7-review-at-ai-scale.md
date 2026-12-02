# M7: review at AI scale (DRAFT)

Goal: make big and agent-made pull requests reviewable in the app faster than on github.com. The person still decides; the app explains and orders the work.
Branches: `feat/agent-aware-inbox`, `feat/since-last-review`, `feat/risk-order`, `feat/bot-threads`, `feat/file-explain`. Skills: `github-api`, `swift-app-conventions`.

## Why now

- **Review is the bottleneck.**
  - LeadDev 2026: 45% of engineers name review as their top bottleneck.
  - LinearB (8.1M PRs): AI-assisted PRs are 408 lines vs 157 (P75), and agentic PRs wait 17.6 h vs 3.4 h for pickup ([benchmarks](https://linearb.io/library/engineering-benchmarks-and-research)).
  - Octoverse 2026: more than 40% of PRs start with an agent ([Octoverse](https://github.blog/news-insights/octoverse/octoverse-commits-pushes-reach-new-highs-in-2026-as-developers-build-with-agents/)).
- **Trust needs verification.** Stack Overflow 2026: 48% trust AI output only "when I can easily verify", and 93% want source attribution ([survey](https://survey.stackoverflow.co/2026/ai)).
- **Bot reviews add noise.** In a study of 54,791 agent review comments, unresolved ones were mostly incorrect or intentional; inline suggestions were the comments people acted on.
- **Rivals.** GitKraken moved PR review to the browser (12.3), Tower's review hasn't shipped, and Nori's reviews are per repository. An account-wide native review is rare.

## Steps

1. [ ] Agent-aware inbox: badge PRs by agent authors, using the author `__typename` `Bot` plus known agent logins. A filter chip toggles "Agent PRs".
   - Count agent PRs waiting longer than a day.
   → verify: decoding test with a bot author; snapshot with the badge
2. [ ] "Since my last review": the diff from the viewer's last submitted review's commit to head (`compare` REST), plus a toggle between "All changes" and "Since my review".
   - Carry viewed marks over for files that didn't change since.
   → verify: tests with a two-review history; live on a throwaway PR in this repo
3. [ ] Risk-ordered files: generated files and lockfiles last (`.gitattributes linguist-generated`, known names), then tests; the rest by churn and size.
   - A "Review order" sort and a short reason per file ("lockfile", "generated", "touched by 3 open PRs").
   → verify: ordering tests; snapshot
4. [ ] Bot-thread triage: group review threads by author type (human, Copilot, other bots), collapse resolved and outdated bot threads, and show bot severity when GitHub gives one (`copilotCodeReviewSeverity`).
   - "Apply suggestion" batches selected suggestions into one commit (`addPullRequestReviewThread`/suggested changes, the existing pending review).
   → verify: grouping tests; live apply on a throwaway PR
5. [ ] Per-file explanations: on-device Foundation Models summarize each changed file in a sentence ("what, why, risk"), map-reduce style within the model's context window (read `contextSize` at run time).
   - Never sends code off the Mac. Cancellable, with progress, cached per head SHA.
   - The QA run (F22) found Explain's summaries weak on real pull requests: judge the new prompts against the old on the same PRs.
   → verify: summarizer tests with a fake model; live timing on a 20-file PR logged
6. [ ] Reviewer load: "Who I'm blocking", meaning review requests waiting on the viewer sorted by age, and "Waiting on others" for the viewer's own PRs.
   → verify: tests from inbox fixtures; snapshot

## Done when

On a 50-file agent PR, the owner can see what changed since their last review, read files in risk order with a one-line explanation each, and dismiss bot noise, all without leaving the app.

## Open questions

- Which bot logins count as agents beyond `Bot` types (Copilot, Claude, Codex, Devin…)? Make the list a setting?
- Should per-file explanations run automatically on open, or only on request? On-device runs take tens of seconds.
