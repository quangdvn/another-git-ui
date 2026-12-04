# M9: Up Next, and review at AI scale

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

1. [x] Up Next: a section at the top of the inbox that ranks every open PR the viewer is part of, per account, into groups:
   - **Ready to merge:** the viewer's, approved, checks passing, mergeable;
   - **Blocked:** the viewer's, with failing checks, conflicts, a branch behind its base, or changes requested. Each says why.
   - **Needs your review:** review requested from the viewer or their team, including re-review after new commits, oldest request first;
   - **Replies for you:** PRs with unread notifications that mention the viewer or answer their comments;
   - **Waiting for reviewers:** the viewer's, with no decision yet;
   - **Drafts.**

   Pin and snooze (until a date, or the PR's next push) are kept locally. The inbox query gains `mergeStateStatus` and the viewer's last review; its rate-limit cost is measured before and after.
   - Amended after measuring (2026-12-04, the owner's three accounts):
     - **Cost:** each section's query gains `createdAt`, `baseRefName`, `headRefOid`, `mergeable`, `mergeStateStatus`, the author's `__typename`, the repository's `viewerPermission`, `viewerLatestReview { state submittedAt commit { oid } }` and the last 5 `REVIEW_REQUESTED_EVENT`s. It still costs 1 point. Over 36 runs per query across the three accounts, the median went from 1.02 s to 1.12 s, and p90 from 1.34 s to 1.57 s. The events add almost nothing (1.11 s without them).
     - **Where:** an Up Next row at the top of the sidebar's Inbox, with the same list and detail as the other sections. The app opens there when there's no saved place.
     - **The groups.** Each PR goes in the first group that fits, and its row says why:
       - **Ready to merge** also needs the viewer's permission to merge (`viewerPermission` WRITE, MAINTAIN or ADMIN) and `mergeStateStatus` CLEAN or HAS_HOOKS. "Approved" includes no review required (`reviewDecision` null). The owner's PRs in other people's repositories read CLEAN, with no decision and READ permission, and they're waiting on the maintainers.
       - **Blocked** lists every reason that applies: checks failing (`FAILURE` or `ERROR`), conflicts with the base (`CONFLICTING` or `DIRTY`), behind the base (`BEHIND`), changes requested, or a branch rule (BLOCKED while approved and passing).
       - **Needs your review:** the Review requests section, minus the viewer's own PRs. The request's time is the latest review-request event naming the viewer, else a team, else the PR's creation. A row says "new commits since your review" when the viewer's last review is on an older commit.
       - **Replies for you:** open PRs with an unread notification whose reason is `mention`, `team_mention` or `comment`. The app already polls `/notifications` every minute, mostly as free 304s. A PR outside the four sections is looked up in one batched query (1 point). Notifications on closed or merged PRs are left out; all of one work account's were.
       - **Waiting for reviewers:** the viewer's other open PRs, whose reason is no decision yet, checks still running, or mergeability not known yet (`UNKNOWN`, which GitHub works out once asked).
       - **Drafts:** the viewer's drafts.
       - Others' PRs that only assign or mention the viewer, with nothing unread, stay in their own sections.
     - **Pin and snooze,** per account, in `up-next.json` under Application Support. Pinned PRs come first, in their own group. Snooze is for a day, for a week, or until the next push (the head commit changes). Snoozed PRs are hidden behind a count that shows them.
     - The sidebar count is the PRs that wait on the viewer: Ready to merge, Blocked, Needs your review and Replies for you.
     - Up Next ranks what the four sections list, the newest 50 of each.
   → verify: ranking tests from fixtures, one per group and edge case; snapshots, light and dark; a real run on the owner's accounts
   - Done 2026-12-04 (`feat/up-next`):
     - **GitHubAPI:** the inbox query reads what Up Next ranks by. The summary keeps those fields as optionals, so an inbox saved by an older build still shows. `openPullRequestSummaries` reads the replied-to PRs that no section lists in one query, passing their names as variables, and keeps the open ones.
     - **AppState:**
       - `UpNext.rank` places each PR in a group with its reasons.
       - `UpNextMarks` holds the pins and snoozes, per account, in `up-next.json`.
       - `InboxStore` takes the poller's unread threads every minute. It reads the replied-to PRs outside the sections once between refreshes, and all of them again after each refresh.
     - **Where:**
       - Up Next is at the top of the sidebar's Inbox, with a count of the PRs waiting on the viewer, and it's in ⌘K.
       - The app opens there when no place was saved, and goes back there when the shown repository is removed.
     - **Rows:** each row says why it's there, in its group's color. Its menu, also its VoiceOver actions, pins, snoozes (for a day, a week or until the next push), unsnoozes, and opens the PR on GitHub. Snoozed PRs are behind "Snoozed N · Show".
     - **From the code review**, each with a test that fails without its fix:
       - A snooze until the next push on a reply's PR was dropped at every launch: the first refresh pruned it before the replies were read. Such a snooze is now kept until its PR has gone 30 days without being listed. The 30 days count from when it was last listed, for pinned PRs too, after the review's second and third looks.
       - Also: once a pinned PR's snooze is over, its mark keeps only the pin. The row menu offers Unsnooze only while a snooze is on.
       - The viewer's own PRs never reached Replies for you. One that would otherwise wait, or is a draft, now goes there.
       - A reply lookup still running when a refresh read everything again replaced what the refresh found, bringing back a merged PR. An answer now changes the list as it is, and one older than the refresh's is dropped.
     - **From the real run:** a selected row's reason was hard to read in its group's color on the accent fill. It now takes the title's color.
     - **Real run** in the installed Release build, on the owner's three accounts:
       - quangdvn: Up Next 0, with three PRs in other people's repositories under "Waiting for reviewers", each "Waiting for a maintainer".
         - Pin to Top moved one to Pinned, keeping its reason. "Snooze for a Day" hid another behind "Snoozed 1".
         - Both survived a relaunch through `up-next.json`. Unsnooze and Unpin then put them back.
       - A second account: Up Next 3. Two of its PRs were under Ready to merge ("No review required"), and a review request from 11 months ago under Needs your review.
       - A third account: Up Next 2, two review requests, oldest first (6 months, then 2 weeks ago). Selecting one opened its detail.
       - The unified log read "inbox: replies looked up=3 open=0" for an account's three unread comments on merged PRs.
       - Switching accounts in the app left gh's active account as it was. Settings ▸ Accounts' gh switch was off for the run, then turned back on.
       - With the review's fixes in: ⌘K ▸ "Up Next" went there from a repository's page.
     - Snapshots in light and dark. The full suite: 468 tests, zero warnings.
2. [x] Agent-aware inbox: PRs by agents get a badge, from a `Bot` author type or a known agent login. A filter chip shows only them, with a count of those waiting longer than a day.
   - Amended after measuring (2026-12-04): GraphQL gives every app author the type `Bot`, coding agents and dependency bots alike. The agents seen were `copilot-swe-agent`, `claude`, `devin-ai-integration`, `cursor`, `google-labs-jules` and `chatgpt-codex-connector`; the dependency bots `dependabot`, `renovate` and `github-actions`.
     - So the badge names the agent from a list in the code: Copilot, Claude, Devin, Cursor, Jules, Codex. Other `Bot` authors get a plain "Bot" badge, and the Agents chip shows only the named agents.
     - "Waiting longer than a day": opened more than 24 hours ago, and neither approved nor sent back.
     - A PR an agent made under a person's account, such as Codex in the cloud or Claude Code on a laptop, looks like that person's and gets no badge.
   → verify: a decoding test with a bot author; a snapshot with the badge
   - Done 2026-12-04 (`feat/agent-aware-inbox`):
     - **GitHubAPI:** the inbox query reads the author's type (`__typename`) into `authorIsBot`. It's optional, so an inbox saved by an older build still decodes.
     - **AppState:**
       - `PullRequestAgent`: a `Bot` author whose login is on the list gets that agent's name; any other `Bot` is a plain "Bot". A person is never an agent, whatever their login: someone can be called "claude".
       - `AgentsSummary` counts the agents' PRs, and those waiting over a day: opened more than 24 hours ago, and neither approved nor sent back.
     - **AppUI:**
       - the badge shows on inbox and Up Next rows, and in a PR's header next to "wants to merge";
       - an Agents chip appears above a list that has agents' PRs ("Agents 1 · 1 waiting over a day"), and shows only those PRs.
     - **Real run** in the installed Release build:
       - None of the owner's three accounts has an open PR by an app, so the chip stayed hidden and no row had a badge.
       - Public PRs opened by link showed their badge in the header: "Copilot" for Copilot's coding agent, and "Claude" ("By Claude, a coding agent"). Dependabot's showed "Bot" ("By an app").
       - The rows and the chip were checked in snapshots, light and dark.
     - **From the code review**, each with a test that fails without its fix:
       - **Reviewed agents' PRs counted as waiting.** GitHub's `reviewDecision` is null wherever the base branch requires no reviews, so agents' PRs that were approved or sent back still counted.
         - The inbox now also reads approvals and requests for changes, `reviews(states: [APPROVED, CHANGES_REQUESTED], last: 20)`, and each reviewer's latest one decides. It's still 1 point a section; the app's refresh logged `cost=4` for the four.
         - `latestReviews` would turn an approval followed by a comment into COMMENTED (three next.js PRs), and `latestOpinionatedReviews` left out a repository owner's approval.
         - Up Next's ranking of the viewer's own PRs uses it too: one sent back where reviews aren't required showed under Ready to merge.
         - None of the owner's PRs ranks differently: none with a null decision has an approval or a request for changes.
       - **The Agents filter misbehaved:**
         - it outlived its chip, so it came back by itself with the next agent's PR;
         - one filter served every section;
         - it could hide a PR chosen with ⌘K.

         It's now kept per list in the inbox's store. It ends once its list has no agents' PRs, and goes off when a PR is chosen that it hides. Turning it on drops a selection it hides, which would otherwise read as a new choice the next time the list appeared, and turn it off again (the review's second look).
     - The full suite: 479 tests, zero warnings.
3. [x] "Since my last review": the diff from the viewer's last review's commit to the head (REST `compare`), with a switch between "All changes" and "Since my review".
   - Viewed marks carry over for files unchanged since.
   - Amended after measuring (2026-12-04):
     - REST `compare` takes only `base...head`; `base..head` is a 404. When commits were only added since the review (`status` "ahead"), that range is what changed since.
     - When the branch was rewritten (`status` "diverged"), it would start where the two histories meet, showing reviewed work again. The switch then says the branch was rewritten since the review, and stays on All changes.
     - The commit comes from `viewerLatestReview`, which the PR detail reads too.
     - GitHub keeps a file viewed until it changes, then reports it `DISMISSED`. So the marks should carry over by themselves; the live test checks that.
   - Amended after measuring (2026-12-04, before building it):
     - **Merging the base:** a branch that merged its base since the review makes `reviewed...head` show everything the merge brought in. GitHub's Update branch button makes such a merge. On a vscode fork PR, a merge of main brought 300 files, the API's cap on a comparison's files.
     - **So the PR's commits since the review are read** (`GET …/pulls/{n}/commits`, up to 250), each with its parents:
       - No merges among them: the comparison is what changed since.
       - Some merges: only the files the other commits changed are shown, each other commit's files being one request (`GET …/commits/{sha}`). A note says the base's own changes to those files show too.
     - **When it stays on All changes,** the switch says why:
       - the reviewed commit isn't among the PR's commits, so the branch was rewritten;
       - the comparison was cut at 300 files and misses one of those files;
       - GitHub's list of the PR's commits is full, so some may be missing (added while fixing the review's findings, below).
     - **Comments** in Since my review go only on the new side, whose line numbers are the head's. Threads on the old side aren't placed there.
   → verify: tests with a two-review history; live on a throwaway PR in this repo
   - Done 2026-12-04 (`feat/since-last-review`):
     - **GitHubAPI:**
       - the PR detail reads `viewerLatestReview` and its commit;
       - `pullRequestCommits` pages the PR's commits (the newest 250), with their parents;
       - `compare` reads `reviewed...head` with `per_page=1`, as the files come with any page;
       - `commitFiles` reads a commit's paths.
     - **AppState:**
       - `ChangesSinceReview.make` decides what to show. The commits since the review are those the reviewed commit doesn't reach through its parents. With only those, it's the comparison. When one of them brings in the base, it's only the files the others changed, and it notes the merge. A reviewed commit no longer among the PR's (or a comparison that isn't "ahead") counts as a rewrite. A comparison cut at 300 files that may miss one counts as too many.
       - `PullRequestStore.loadSinceReview` reads it once for each reviewed commit and head, so a push reads it again.
     - **AppUI:**
       - the Files tab gets "All changes | Since my review" once the viewer has reviewed an older commit, with "N files since your review" and a note when it can't tell the changes apart;
       - in Since my review, comments go only on the new side, and threads on the old side aren't placed.
     - **Live** on a throwaway draft PR in this repo (#134, closed with both of its branches deleted):
       - A comment review on the first commit, with both files marked viewed. After a second commit changed one file, GitHub reported that file DISMISSED and the other still VIEWED. So the marks carry over as the plan expected, and the app showed exactly that.
       - Since my review showed "1 file since your review": that file's change from the reviewed commit (+2 −1), its Viewed box unticked. The old side's lines offered no comment, and the new side "Comment on Line 3".
       - The PR was pointed at a stand-in base branch, which was merged into its branch, and then one more commit came. The log read "since review files=2 baseMerged=true in 1229 ms". The view listed the two files the author changed, without the base's own new file, and said "test/since-my-review-base was merged in since your review, so its own changes to these files show too."
       - A force-push rewrote the branch: "since review unavailable rewritten in 499 ms", and the note "The branch was rewritten since your review… Showing all changes."
     - **From the real run:** the note wrapped with `.fixedSize(horizontal: false, vertical: true)` set the window's minimum height. The split view was laid out 1,353 pt tall in an 858 pt window, which pushed the sidebar's footer off the bottom. The note now sits under the switch with a line limit. A test checks the bar's height at zero width, which was 865–1,177 pt before.
     - Snapshots in light and dark.
     - **From the code review** (each fix with a test that failed before it):
       - Switching between the two modes could leave a file's first lines drawn from the other mode. Both diffs number a file's lines from 0, so a segment kept its ID, and its view redrew only when the ID changed. On a stale "−" row, a comment would go to the wrong line. The view now compares the segment's lines.
       - "Since" was what GitHub lists after the reviewed commit. GitHub lists by date, so a side commit merged in after the review can come before it. It's now every commit the reviewed commit doesn't reach through its parents.
       - A load started while another ran returned at once. If the head moved mid-load, the Files tab could spin for good. Now only the latest load stops the spinner, and a result or an error is kept only for the reviewed commit and head it was read for.
       - A file the base renamed through the merge was dropped; it's now matched under its old name too. A commit whose files fill GitHub's page of 300 counts as too many.
     - **Found while fixing them:**
       - GitHub lists only a PR's newest 250 commits, through REST and GraphQL alike. On nodejs/node#65461, 388 commits, both gave positions 138–387 of `compare`'s. A review further back read as a rewrite, and an earlier commit of the author's could be missed. A full list now stays on All changes: "GitHub lists only the newest 250 of this pull request's commits…".
       - A merge of the PR's own commits, as `git pull` makes, counted as merging the base: it said "main was merged in" and asked for each commit's files. Now only a commit with a parent that's neither the PR's nor one the review saw brings in the base. That's a merge of the base, or (the review's second look) a side line started from a newer base.
     - **Real run, after the fixes,** on a throwaway draft PR in this repo (#135, closed with its branches deleted). It was branched before #133, and README lines 14 and 55 changed in R, which got a comment review. A side commit X, dated an hour before R, adds `test-since/x.md`. GitHub listed X before R.
       - X merged in, then line 55 changed again: "since review files=2 baseMerged=false in 473 ms". The view listed README (line 55 only) and x.md, with no note.
       - Then main merged in: the comparison listed 4 files, the two #133 brought among them. The log read "files=2 baseMerged=true in 1121 ms", and the view listed README and x.md with "main was merged in since your review…". Taking the commits listed after R would have dropped x.md.
       - In both layouts, switching All changes → Since my review → All changes drew README's line-14 hunk and then line 55 in All changes, and only line 55 in Since my review. That held both ways once the result was cached.
     - The full suite: 495 tests, zero warnings.
4. [x] Risk-ordered files. A "Review order" sort puts generated files and lockfiles last (`.gitattributes` `linguist-generated`, known names), then tests, and the rest by churn and size. Each file gets a short reason, such as "lockfile", "generated" or "touched by 3 open PRs".
   - Amended after measuring (2026-12-04):
     - Reading the paths of the 50 most recently updated open PRs costs 1 point. It took 1.3–2.1 s on microsoft/vscode and vercel/next.js, which have about 3,000 open PRs each; 100 PRs took 3.6–3.8 s.
     - So "touched by N open PRs" counts among those 50. They're read after the files show, and kept for 10 minutes per repository.
     - Churn is the lines the file changes in this PR; files' histories aren't read.
     - `linguist-generated` comes from the `.gitattributes` at the repository's root, at the head commit.
   → verify: ordering tests; a snapshot
   - Done 2026-12-04 (`feat/risk-order`):
     - **GitHubAPI:** `gitAttributes` reads the head's `.gitattributes` through the base repository, which has a fork's head too (kubernetes/kubernetes, 1 point). `openPullRequestPaths` reads the first 100 paths of the 50 most recently updated open PRs, with the query's cost.
     - **AppState:**
       - `GitAttributes` reads `linguist-generated` and `linguist-vendored` as linguist does (any value but `false` sets one; `-` and `=false` unset it; `!` leaves it to linguist's own rules). Its patterns follow git's: without a slash at any depth, with one from the root, `**` for any number of folders.
       - `ReviewOrder` puts code first, the most changed first, then tests, then generated files, vendored code and lockfiles, by known names where `.gitattributes` doesn't say. A file's reason reads "test", "generated", "vendored" or "lockfile", then "touched by N open PRs". The count leaves out the PR itself, and a renamed file also counts under its old name.
       - `OpenPullRequestsCache` keeps a repository's open PRs' paths for 10 minutes, shared by its PRs. PRs opened together share one request, and a failure isn't kept.
     - **AppUI:** the Files tab's Order menu offers By path or Review order, and remembers the choice. Each file's reason shows under its path. The order is worked out off the main actor and kept until the files, or what orders them, change.
     - **Live** on kubernetes/kubernetes, read-only:
       - #140473, 32 files: "review order attributes=7 open=50 cost=1 in 1765 ms". All 32 files came in the order, and with the reasons, worked out separately from the API's file list. The 4 `zz_generated` files came last, one of them "generated · touched by 2 open PRs".
       - #144662, 254 files, an otel bump: the first build put 211 `vendor/` files first as code, the 17,233-line one on top, ahead of the go.mod files that bumped them. So vendored code was added: linguist's `linguist-vendored`, and folders from its vendor.yml (vendor, node_modules, bower_components, dist, Carthage, third party). Now the 43 go.mod and code files come first, the root go.mod "touched by 3 open PRs". From the 44th file come vendored code, generated files and lockfiles, by size. The 46 headers read while scrolling came in exactly the order worked out.
     - **From the code review:** the head's `.gitattributes` is the PR author's file.
       - A matcher that backtracked took seconds a file, on the main actor, for one line of many `**/`. Matching now keeps a table of where the parts reach, so its time grows with the pattern and the path (40 `**`: 30 s → instant).
       - Lines of 2,048 bytes or more are ignored, as git does. Measured with Apple Git 2.54: 2,047 bytes apply.
       - The work is counted as it's done, up to one to two seconds' worth, then the `.gitattributes` is left out and known names decide. The review's second look found that an estimate made up front missed long parts against long names. `fnmatch` took 1.6–2.6 ns per pair of their bytes, and up to 4.5 ns in brackets of character classes, so one such file ran 11.8 s within a 0.2% estimate. It now stops after 0.64–0.79 s.
       - The review's third look found work that wasn't counted: each try scanned the part for wildcards (a 1,000-byte part at 300 places ran 13.6 s), and rules for the other mark were walked free (50,000 lines, 3.7 s). Each part is now read once with the file, and each mark keeps its own rules: 9 ms and 3–4 ms.
       - GraphQL cuts a blob's text at 512,000 bytes (kubernetes's 4.38 MB swagger.json, `isTruncated: true`). A cut `.gitattributes` would lose its last rules, and the last match wins, so it's left out. Reading one up to that size takes 32 ms, off the main actor, and a read for an older head isn't kept.
       - The order is worked out off the main actor, and a superseded order stops. Kubernetes's 7 rules against 3,000 files take about 20 ms.
       - The new matcher gave the old one's answers on 377,490 random patterns and paths (the review's own check).
     - Snapshots in light and dark. The full suite: 514 tests, zero warnings.
5. [x] Bot-thread triage.
   - Review threads are grouped by author: people, Copilot, other bots. Resolved and outdated bot threads collapse, and Copilot's severity shows.
   - "Apply suggestions" commits the selected suggestions to the PR's branch in one commit. GitHub has no API to apply a suggestion, so the app writes the files with `createCommitOnBranch`, guarded by `expectedHeadOid`.
   - Amended after checking the schema (2026-12-04):
     - Copilot's marks are on each review comment: `isCopilotCodeReview`, and `copilotCodeReviewSeverity` (LOW, MEDIUM or HIGH). A thread goes in its first comment's author's group.
     - The fields are asked for only where the server has them: host features look up `CopilotCodeReviewSeverity`, so Enterprise Server's queries don't fail.
     - There's still no mutation that applies a pull request suggestion; the only one is for issues. `PullRequest.viewerCanApplySuggestion` says whether to offer the button.
     - Only suggestions in current threads, on the new side, can be applied. Two that overlap can't go in the same commit.
   → verify: grouping tests; applying on a throwaway PR in this repo, then checking the commit's diff
   - Part one done 2026-12-04 (`feat/bot-threads`), grouping. Apply suggestions is part two.
     - **GitHubAPI:**
       - Each review comment says whether an app wrote it (its author's `__typename` is `Bot`), and has Copilot's marks.
       - github.com has those fields, checked live on microsoft/vscode#351978: Bot `copilot-pull-request-reviewer`, `isCopilotCodeReview: true`, `copilotCodeReviewSeverity: MEDIUM`. Another server (GHE.com, GHES) is asked once a launch whether it has the `CopilotCodeReviewSeverity` type. A failed answer counts as no.
     - **AppState:** `ThreadGroup.make` puts each thread in its first comment's author's group: people, Copilot (by its mark, or by its app's name where a server has no marks) or other bots. A bot's resolved and outdated threads are kept apart.
     - **AppUI:**
       - The overview's review threads come in groups, headed "People · 4", "Copilot · 6" and "Other bots · 1" once any bot has a thread. Each bot group's resolved and outdated threads fold under "N resolved or outdated".
       - Copilot's threads carry a High, Medium or Low pill.
       - In the diff, a bot's outdated thread starts folded too.
     - **Real run** of the installed Release build, read-only:
       - microsoft/vscode#351809 (merged, "threads=10"): "People · 4", all shown though settled, then "Copilot · 6" folded. Unfolded, the pills read Medium, Medium, High, Medium, High, Medium. In the Files tab, the Copilot threads showed "2 comments · High · Outdated · Resolved", folded behind Show.
       - microsoft/vscode#351933 (open): "Copilot · 8", all current and unfolded: High ×3, Medium ×5.
       - github.com asked no host features first.
     - **From the code review** (each fix with a test that failed before it):
       - The first version read the server's host features. They also ask `/agents/tasks`, so the first load on another server waited on two requests, and a failed read was repeated after every action. It also broke a test of the requests made on such a server. It's now the one type, once a launch.
       - Unresolving a folded thread left it folded with no Show, as the diff keeps a thread's view by its ID. That was older than this step. A thread now unfolds when it's unresolved, and a folded one always offers Show. A test hosts the view in a window, as the app does.
     - Snapshots in light and dark. The full suite: 520 tests, zero warnings.
   - Part two done 2026-12-04 (`feat/apply-suggestions`), Apply suggestions.
     - **GitHubAPI:**
       - The detail asks for `viewerCanApplySuggestion`, the head's repository (`headRepository { nameWithOwner }`, for a fork), each thread's `startDiffSide` and each comment's `isMinimized`.
       - `fileTexts` reads the files at the head in one query, `object(expression: <head>) { ... on Commit { fN: file(path: $pN) { mode object { ... on Blob { oid text … } } } } }`, with the paths in variables.
       - `createCommit` runs `createCommitOnBranch` with `expectedHeadOid`, and the files as base64.
     - **AppState:**
       - A comment's suggestion is its one `suggestion` block, read as CommonMark reads fences. A block inside another fenced block is only an example, and the block's lines lose its fence's indent.
       - Suggestions are offered from unresolved, current threads on the new side, but not from comments hidden on GitHub.
       - Applying works from the end of each file up, keeping every line's ending and the file's last newline, and refuses suggestions that overlap.
       - `PullRequestStore.applySuggestions` commits on the loaded head, resolves the threads, and reads the detail again.
     - **AppUI:**
       - "Apply N Suggestions…" on the review threads opens a sheet listing each suggestion: where it goes, who wrote it, Copilot's pill, and its whole new text.
       - Nothing starts ticked. Select All ticks every suggestion that changes lines no other one does. Ticking one blocks the others on its lines.
       - The commit message defaults to "Apply suggestions from code review".
     - **Real run** of the installed Release build, on throwaway PRs #139, #140 and #141 in this repository (closed, with their branches deleted):
       - **#139.** Three suggestions went into one commit, `160b427`, "Apply suggestions from code review" (verified):
         - LF file: a one-line fix, and two lines joined into one.
         - CRLF file without a final newline: a line deleted, leaving the bytes `alpha\r\nbeta\r\ndelta`.
         - Their threads were resolved. A fourth suggestion, on the same line as the first, was held back.
       - **#139, the branch moved:** I pushed outside the app after it loaded. GitHub refused the commit (`STALE_DATA`), and the sheet said why. The app read the pull request again, and the retry committed `076e259` on the new head.
       - **#139, a line changed:** after a push that changed a suggestion's line, the suggestion dropped out of the sheet, and the button read "Commit 0 Suggestions", disabled.
       - **#140:** an executable script, a Latin-1 file, a suggestion fence inside an example, and an indented fence.
         - The example wasn't offered, and the indented one read "ONE".
         - Committing all of them was refused, naming the script, then the Latin-1 file.
         - The other two went into `25c3245`. The script kept `100755` and the Latin-1 file kept its bytes.
       - **#141:** a suggestion, its revision in a reply, another suggestion, and one hidden as spam.
         - The hidden one wasn't offered, and the sheet opened with nothing ticked.
         - Select All ticked only the third. Ticking the revision blocked the original.
         - `e30b06e` held exactly those two.
       - The 5a fix, seen live: a folded thread that someone else unresolved unfolded at the next reload, with its reply box.
     - **From the real runs and the code reviews** (each fix with a test that failed before it):
       - When the branch moved, the sheet showed GitHub's "Pull and try again", and a retry failed the same way. The app now reads the pull request again and says so. It does the same when a suggestion's lines are gone.
       - A chosen suggestion that dropped out on reload still counted on the button. The sheet now counts only listed suggestions.
       - `createCommitOnBranch` writes plain files only, so a suggestion on an executable would drop its `x` bit, and one on a link would turn it into a file. Only mode `100644` files are now written.
       - `Blob.text` is GitHub's conversion to UTF-8: committing it would rewrite a Latin-1 file whole. A file is now written only when its text hashes to its blob ID (SHA-1 or SHA-256, by the ID's length). Checked live: this SHA-256 repository's UTF-8 file matched, and the Latin-1 file didn't.
       - The parser took a `suggestion` fence inside another fenced block, such as an example, for a real one. Committing an empty example would have deleted the lines. It also kept the fence's indent on each line, which GitHub drops.
       - The sheet showed only six lines of each suggestion but committed them all, and it ticked every suggestion, including hidden ones, and the older of a suggestion and its revision.
     - Snapshots in light and dark. The full suite: 531 tests, zero warnings.
6. [x] Better Explain (QA F22: weak summaries on real PRs).
   - On-device, each changed file gets a one-sentence summary (what, why, risk), and the PR's summary is built from those. The work is split to fit the model's context, read at run time (`contextSize`).
   - Code never leaves the Mac. The work is cancellable, shows progress, and is cached per head SHA.
   - The new prompts are judged against the old ones on the same PRs before they replace them.
   - Amended (2026-12-04):
     - Explain already reads `contextSize` at run time and splits a large change into parts.
     - What changes: each file gets its own sentence, shown beside it in the file list, and the PR's summary is written from those sentences.
     - The results are kept for the session, per PR and head commit.
   - Researched (2026-12-05) with AFM 3 Core Advanced on macOS 27.2 (8,192 tokens). The prototype was a temporary test, not committed. It ran on 5 real PRs: #94, #142 and #131 (8, 13 and 24 files), and two Go PRs of `cli/cli` read through the API (10 and 17 files).
     - **Why today's Explain is weak:**
       - It packs several files into one request, which loses their boundaries. It then credits code to the wrong file, such as a plan `.md` "introducing" a function, and quoted 6 names that aren't in the diff.
       - It's slow because input costs more the longer it gets. Reading 0.9k tokens took 1.2 s, 2.8k took 3.8 s, and 5.5k took 10.4 s. Each request also costs 0.35 s, writing costs about 28 ms a token, and requests share no cache.
       - Its packed request failed on the token-revocation PR ("May contain unsafe content").
     - **Measured:** today's Explain took 44, 97 and 150 s, and failed on the first Go PR (45 s on the other). The new way took 24, 29 and 50 s, and 28 and 38 s on the Go PRs. Its summaries quoted no names that aren't in the input; its file sentences, 1 in 77. Running 2 requests at a time is 11% faster, and 4 at a time is no better.
     - **Per file** (map):
       - One request per file, in review order (step 4), at most 2 at a time.
       - Settings: greedy sampling, and `SystemLanguageModel(guardrails: .permissiveContentTransformations)` (macOS 26.0+, text answers).
       - The answer is one sentence of at most 20 words, up to 60 tokens. Code names its main function or type, tests say what they check, documentation says what it now explains. It says what the file does, not why: given the PR's title, the model only repeated the title.
       - The input is capped at about 2,000 tokens (at most half of a 4,096-token context, which is what macOS 26 before 26.4 reports). Whole hunks go in order. A hunk over the cap is cut, never dropped: dropped new files got made-up sentences. A large new file is sent as its outline: comments and lines indented at most one level. The sections of the hunks left out are listed.
       - A fixed note replaces the model for binary files, generated, vendored and lock files (step 4's kinds), deleted files and pure renames.
       - A refused file gets a note, and the rest go on.
       - Each sentence shows beside its file as it arrives. At most 40 files are read; the rest are named.
     - **Summary** (reduce):
       - The input is the title, the description, and the sentences grouped as code, tests and documentation, with documentation last. A plan's sentence describes more than the PR, and once misled the summary.
       - The answer is one sentence, then 2–4 bullets on themes rather than files, up to 250 tokens, in 7–13 s. Listing files one by one only repeated the sentences.
       - Drop "Check:": it was a plain fact or a generic remark in 4 of 5 runs. Step 4's reasons show the risk.
       - A summary built from paths and hunk headings alone (6–10 s) was vague and wrong, so don't use it.
     - **Other rules:**
       - A change of 1 file stays one request.
       - Cache per file in memory, keyed by a hash of its prompt and the model variant, so a push re-asks only the changed files and the summary.
       - Count the code spans a sentence quotes that its input doesn't contain, log the count, and drop their code style.
       - Wait and retry on `rateLimited`, which a background app can get.
       - Commits, branches, stashes and working changes use the same pipeline.
       - Prior art matches: PR-Agent's walkthrough is one line per file, reused in later prompts, and CodeRabbit groups related files into rows.
   - **Build log** (2026-12-05, branch `feat/file-explain`; updated as it goes):
     - [x] Pipeline in `Summaries` (`FileSummaries.swift`): a request per file, 2 at a time, in the order given; notes instead of requests; a cut hunk, a new file's outline and the left-out sections; the summary from sentences grouped as code, tests, documentation; at most 40 files read; `SummaryCache` by SHA-256 of variant, instructions and prompt; made-up code spans lose their code style (count logged). A change of 1 file stays one request, so the old part packing (`pack`, `maxParts`, part prompts) is gone.
     - [x] `FoundationTextModel`: greedy sampling, permissive guardrails, refusals as `ModelRefusal`, waits and retries on rate limiting, `variant`.
     - [x] `SummaryStore`: `fileSentences` as they arrive, a cache kept for the PR, `startFresh()` for "Write it again". A PR's files are read in review order, with notes for generated, vendored and lock files, deleted files and pure renames.
     - [x] UI: each sentence under its file's name in the Files tab; progress "Read n of m files…".
     - [x] Tests: `SummarizerTests` (23 with the rest of `SummariesTests`), `SummaryStoreTests`, and snapshots `file-sentences-light/dark`. A test caught `latest.swift` being grouped as a test.
     - [x] Live runs on the 5 PRs, old (a clean worktree of `main`) beside new, one after the other on the same Mac (`AGUI_LIVE=1 AGUI_SUMMARY_PR=<n> [AGUI_SUMMARY_REPO=cli/cli] swift test --filter SummaryLiveTests`):

       | PR | files | old | new |
       |---|---|---|---|
       | #94 | 8 | 26.3 s | 13.7 s |
       | #142 | 13 | 53.8 s | 18.1 s |
       | #131 | 24 | 90.8 s | 31.5 s |
       | cli/cli #15100 (Go) | 10 | failed: "safety guardrails were triggered" | 17.3 s |
       | cli/cli #15083 (Go) | 17 | 30.3 s | 22.0 s |

       - Better: the old summary of #142 put `applySuggestions` "in `.agents/skills/github-api/SKILL.md`"; the new one names the right types. The new one read #15100, which the old one refused.
       - Worse: on #15083 the old summary had a bullet for each file and was more specific than the new themed bullets, which can be generic ("both rely on identity tracking…"). The sentences beside the files keep that detail.
       - The summaries have no "Check:" bullet, as planned.
     - [x] Code review (`/code-review high`, 8 findings), all fixed, each with a test that failed before the fix except the first:
       - Explain read the PR's files in review order with `ReviewOrder.make` on the main actor, which can take a second or two on a large `.gitattributes`. Now `ReviewOrder.ordered`, off the main actor (no test: only a timing one could tell).
       - A lone file with a note (a lockfile) was sent whole, so its note is sent instead.
       - A file the model refused or left empty was in the summary's input as if it were a sentence. It's now only named under "Also changed, not read". An empty answer isn't cached.
       - Partial sentences stayed beside the files after a cancel or a failure. They're dropped.
       - `README.md (staged)` was grouped as code, and `requirements.txt` as documentation.
       - The cache is bounded (1,000 answers, then it starts over).
       - The context-window retry named only macOS 26's error: the macOS 27 one counts too (not testable: Foundation Models' errors can't be built outside it).
     - [x] Full suite: 553 tests with `swift test`, no failures, and zero warnings after touching every source file. `xcodebuild … build test` passed 547 (the 6 of `RepositoryWatcherTests` skipped: it waits for file events that never come in the agent's sandboxed shell, and passes under `swift test`). Its only "warning:" lines are Xcode's App Intents note.
     - [x] Real run of the installed Release build, driven by a click at screen coordinates through System Events (its accessibility tree reads empty, but clicks land), then the screen and the log:
       - `another-git-ui://pr/quangdvn/another-git-ui/142`, then Explain: the summary card appeared, and the log said `summary: pull request files=13 in 18199 ms`, as in the headless run.
       - Files tab: each file's sentence under its name, with a sparkle, such as "Adds bot-thread triage with grouped views, suggestion application via GitHub API, and branch-aware commits." under the plan's file.
     - [x] PR #146, CI green, squash-merged as `0494c1d`.
     - [x] **Released as v0.7.0** (2026-12-05, 18:30 UTC; `d8affae`, CI green on `main`; the draft built by `release.yml`, then published):
       - The draft's zip: SHA-256 `a9af5428…` equals the notes'; `codesign --verify --deep --strict` passes, `flags=0x10002(adhoc,runtime)`, `TeamIdentifier=not set`, `x86_64 arm64`, no sandbox entitlement, version 0.7.0 (7).
       - That app installed and run: Explain on #131 (24 files) took 29,498 ms in the log, and the Files tab showed the sentences. BF-22's commit sequence (below) was right too.
       - The published asset's SHA-256 and CDHash (`5f7087de…`) equal the tested app's.
     - [x] Found by the owner in the installed build while this was being prepared: **BF-22**, the Working changes row keeping old counts after a commit (not from step 6). Fixed in #149 and released in v0.7.0.
   → verify:
   - Summarizer tests with a fake model: map then reduce; a cut hunk and a new file's outline; fixed notes; a refused file; the cache; at most 2 requests at a time.
   - The same 5 PRs, old and new side by side, with their times. The 24-file #131 should take about 50 s.

## Done when

- The owner opens the app and sees, in order, what they can merge, what's blocked and why, and whose review they're holding up.
- On a 50-file agent PR, they see what changed since their last review, read files in risk order with a reason each, and dismiss bot noise, without leaving the app.

## Open questions

- Which logins count as agents besides `Bot` authors (Copilot, Claude, Codex, Devin…)? Should the list be a setting? Answered 2026-12-04: every app is a `Bot` in GraphQL, dependency bots included. So a list in the code names the agents, and other bots get a plain badge (step 2). No setting until one is asked for.
- Should per-file explanations run when a PR opens, or only on request? On-device runs take tens of seconds. Answered 2026-12-04: only on request, from Explain.
