# M9: land and CI cockpit (DRAFT)

Goal: make "is it ready, and why not?" one glance, and the fixes a click: required checks and reviews, rules, the merge queue, failed jobs, deployment approvals. Also make notifications something to work through, not a feed.
Branches: `feat/merge-readiness`, `feat/merge-queue`, `feat/ci-actions`, `feat/notification-triage`. Skills: `github-api`.

## Why now

- **Landing broke in public.** On 2026-04-23 GitHub's merge queue silently reverted changesets ([status](https://www.githubstatus.com/incidents/zsg1lk7w13cf)), and trust in landing dropped. GitHub is redesigning the merge box itself (PR Overview, [preview 2026-11-05](https://github.blog/changelog/2026-11-05-new-pull-request-overview-page-in-public-preview/)).
- **APIs.**
  - GraphQL `enqueuePullRequest`/`dequeuePullRequest`/`mergeQueueEntry` (schema checked).
  - `GET /repos/{o}/{r}/rules/branches/{b}` explains the rules with only `repo` (checked).
  - Re-run, re-run-failed and `pending_deployments` reviews need `repo` (per the docs; writes not yet tested).
- **Notifications changed under users.** Retention is down to 3 months ([2026-04-24](https://github.blog/changelog/2026-04-24-changes-to-notification-retention-and-archived-repository-watches/)), reasons follow a priority since 2026-12-01, and there are new reasons: `agent_session_finished`, `approval_requested`, `ci_activity`.
- **Rivals.** Nori has CI re-run and cancel. Gitify, Neat and Trailer show the demand for menu-bar triage.

## Steps

1. [ ] Merge readiness card: each requirement with its state and a fix.
   - Requirements: required reviews (who), required checks (which failed), conversation resolution, branch up to date, signed commits, rules from `rules/branches`.
   - Fixes: request review, re-run failed, update branch, resolve.
   → verify: decoding tests per requirement; snapshot of a blocked PR
2. [ ] Merge queue: "Add to merge queue" or "Remove" when the base requires one, with the PR's position and the estimated time; done PRs leave the inbox.
   → verify: tests with a queued fixture; live only where the owner has a queue (else skip)
3. [ ] CI actions: Re-run failed jobs, Re-run all, Cancel. "Approve and deploy" for environments waiting on the viewer, which shows only when the viewer can approve.
   → verify: tests; live re-run on this repo's CI
4. [ ] Notification triage: an Inbox ▸ Notifications section grouped by reason (review requested, mention, assign, CI, agent finished, approval requested). Done, Unsubscribe and Snooze (local) per thread, and actions in the banner (Open, Mark Done).
   - Keep a local history beyond GitHub's 3 months (thread IDs and titles only).
   → verify: poller tests per reason; banner action test; real run
5. [ ] Post-merge check: after a merge or queue landing, compare the base branch's new commit with the PR's head tree. Warn when they differ unexpectedly (the 2026-04-23 class of bug).
   → verify: GitEngine test with a fixture where the trees differ
6. [ ] Merge options (QA F20): edit the squash commit's title and message before merging, and offer to delete the head branch afterwards (on GitHub, then prune the remote-tracking ref).
   → verify: mutation tests on a throwaway PR in this repo; real run

## Done when

For any open PR, the app says in one card what blocks it and offers the fix. A failed CI run can be re-run, a deployment approved, and a queue joined without the browser. Notifications can be worked through to zero.

## Open questions

- Is the local notification history wanted, given GitHub's retention cut? It's stored in Application Support, titles only.
