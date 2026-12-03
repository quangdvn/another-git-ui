# M11: land and CI cockpit

Goal: take a pull request from opened to landed without the browser. Open it in the app, answer "is it ready, and if not, why?" at a glance, and make each fix one click: required checks and reviews, rules, conflicts, the merge queue, failed jobs, deployment approvals. Notifications become a list to work through, not a feed.
Branches: `feat/open-pull-request`, `feat/merge-readiness`, `feat/merge-queue`, `feat/ci-actions`, `feat/conflict-preview`, `feat/notification-triage`, `feat/post-merge-check`, `feat/merge-options`. Skills: `github-api`, `git-cli`.

## Why now

- **Landing broke in public.** On 2026-04-23 GitHub's merge queue silently reverted changesets ([status](https://www.githubstatus.com/incidents/zsg1lk7w13cf)), and trust in landing dropped. GitHub is redesigning the merge box itself (PR Overview, [preview 2026-11-05](https://github.blog/changelog/2026-11-05-new-pull-request-overview-page-in-public-preview/)).
- **APIs.**
  - GraphQL `enqueuePullRequest`, `dequeuePullRequest`, `PullRequest.mergeQueueEntry` and `Repository.mergeQueue(branch:)` (schema checked 2026-12-03).
  - `GET /repos/{o}/{r}/rules/branches/{b}` explains a branch's rules with only the `repo` scope (checked).
  - Re-running jobs and reviewing `pending_deployments` need `repo`, per the docs (the writes aren't tested yet).
- **Conflicts.** GitKraken's Conflict Prevention (10.8) and GitLens 19.0's pull preview (Pro) sell early warnings. `git merge-tree --write-tree` (git 2.38 and later) makes them cheap locally.
- **Notifications changed under users.** Retention is down to 3 months ([2026-04-24](https://github.blog/changelog/2026-04-24-changes-to-notification-retention-and-archived-repository-watches/)), reasons follow a priority since 2026-12-01, and there are new reasons: `agent_session_finished`, `approval_requested`, `ci_activity`.
- **The app today.** "Create Pull Request…" opens GitHub's compare page in the browser (CR-13, which left creating it in the app for roll-out 2). The app merges, sets auto-merge and shows checks and their logs. It can't re-run or cancel a job, approve a deployment, join a queue, edit the squash message, or delete the branch afterwards (QA F20).
- **Rivals.** GitLens drafts PR descriptions with AI ([README](https://github.com/gitkraken/vscode-gitlens#readme)). Nori re-runs and cancels CI. Gitify, Neat and Trailer show the demand for menu-bar triage.

## Steps

1. [ ] Open a pull request in the app. CR-13's "Create Pull Request…" opens a sheet instead of the browser.
   - The sheet has the title, description, base branch, reviewers and a draft switch, plus the repository's PR template when it has one.
   - An on-device draft of the description, from the branch's commits and diff, is optional and editable.
   - It's created with the repository's account (CR-03), through `createPullRequest`. The sheet refuses a branch that isn't on GitHub yet, as CR-13's chip does.
   → verify: mutation and template tests; a throwaway PR opened in this repo, then closed
2. [ ] Merge readiness card: each requirement, its state, and its fix.
   - Requirements: required reviews (from whom), required checks (which failed), resolved conversations, an up-to-date branch, signed commits, and the rules from `rules/branches`.
   - Fixes: request a review, re-run failed jobs, update the branch, jump to the open threads.
   → verify: decoding tests per requirement; a snapshot of a blocked PR
3. [ ] Merge queue. "Add to merge queue" and "Remove" when the base branch requires a queue, with the PR's position and estimated time. A PR that lands leaves the inbox.
   → verify: tests with a queued fixture; live only where the owner has a queue, otherwise skipped and noted
4. [ ] CI actions: re-run failed jobs, re-run all, cancel. "Approve and deploy" for environments waiting on the viewer, shown only when the viewer may approve. They're buttons in CR-20's run view.
   → verify: tests; a live re-run on this repo's CI
5. [ ] Conflict preview. For each open PR in a linked clone, and in Compare, `git merge-tree --write-tree` lists the files that would conflict, before anyone merges. A warning pill shows in the inbox and on the PR. It runs when a PR opens, and in the background for linked clones only if measured cheap enough (open question).
   → verify: a fixture with a known conflict; a real run on a throwaway conflicting PR in this repo
6. [ ] Notification triage. Inbox ▸ Notifications groups threads by reason: review requested, mention, assigned, CI, agent finished, approval requested.
   - Each thread has Done, Unsubscribe and Snooze (kept locally). Banners get Open and Mark Done actions.
   - A local history, thread IDs and titles only, outlasts GitHub's 3 months.
   → verify: poller tests per reason; a banner action test; a real run
7. [ ] Post-merge check. After a merge, or a landing from the queue, compare the base branch's new commit with the PR's head tree, and warn when they differ unexpectedly (the 2026-04-23 kind of bug).
   → verify: a GitEngine test with a fixture whose trees differ
8. [ ] Merge options (QA F20).
   - The squash commit's title and message can be edited before merging.
   - "Delete branch" is offered after the merge, unless the repository already deletes head branches (`deleteBranchOnMerge`). It deletes the branch on GitHub, then the remote-tracking ref in linked clones (`git branch -dr`).
   → verify: mutation tests; a merge of a throwaway PR in this repo; a real run

## Done when

- A branch becomes a pull request without the browser.
- For any open PR, one card says what blocks it and offers the fix.
- Conflicts show before merging.
- A failed CI run can be re-run, a deployment approved, and a queue joined without the browser.
- Notifications can be worked through to zero.

## Open questions

- Should conflict preview run for every open PR in a linked clone, or only when a PR opens? It costs CPU on big repositories.
- Is the local notification history wanted, given GitHub's shorter retention? It's stored in Application Support, titles only.
