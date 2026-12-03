# CR-20: GitHub Actions runs in the app

Requested by the owner on 2026-12-03: "`details` redirects us to the web browser, would that be possible to build the details in-app? let say a DAG and user can observe what is the entire graph, which stage is running, completed, pending, error etc. All inside the app? Check the feasibilities and capabilities, if possible then let's roll-out."

Status: done 2026-12-03 (#100), released in v0.4.0.

## Feasibility (checked 2026-12-03)

Yes, with public APIs and nothing new to install:

- **Which checks are Actions jobs.** The PR detail query can read each check run's app (`checkSuite.app.slug`, `github-actions` or `gitguardian`) and its run (`checkSuite.workflowRun { databaseId runNumber workflow { name } }`), with no extra request.
- **State.**
  - `GET …/actions/runs/{id}` gives the run: workflow file path, head SHA, event, attempt, status.
  - `GET …/actions/runs/{id}/jobs` gives every job with its status, conclusion, times, runner and steps. It pages past 100: vercel/next.js's `build_and_test.yml` ran 109 jobs.
  - Revalidating with the ETag answers 304 and spends no rate limit (measured: 4,959 left before and after). So refreshing a running workflow every 5 s is free while nothing changes.
- **The graph.**
  - GitHub's APIs don't return `needs:`. It's in the workflow file, read at the run's commit (`GET …/contents/{path}?ref={sha}`, 1.4 KB for this repo's CI).
  - The app already bundles tree-sitter's YAML grammar, so it can parse the file without a new dependency.
  - Jobs from a matrix are named `job (values)`. Jobs of a called workflow are named `caller / job`, as in next.js's `build-next / build`. So each job the API returns can be matched to the job in the file.
- **Logs.**
  - A finished job's log downloads as today.
  - A running job's log has no public API. Its download link points at storage that's empty until the job finishes (BF-19). So a running job shows its steps live, and its log once it finishes.
  - Log lines start with a timestamp, and each step has a start and an end, so a log can be cut by step.

## Change

- **Opening a run.** In a pull request's Checks, an Actions job opens its run in the app, with that job selected. Other apps' checks keep Details, which opens their site.
- **The run view**, a large sheet:
  - **Header:** the workflow's name, run number and attempt, the event and branch, the state and how long it has taken, and "Open on GitHub".
  - **Graph.**
    - Jobs sit in columns by how far down the `needs:` chain they are, with lines from each job to the ones that need it.
    - Each job shows its state (queued, waiting, running, succeeded, failed, cancelled, skipped) and its duration.
    - A matrix or a called workflow is one box listing its jobs, with a count per state.
    - Jobs in the file that haven't started yet show as Pending.
  - **The selected job:** its steps, each with its state and duration, and the log of the finished job, cut by step and opening at the first failed step.
  - **Live:** while the run isn't finished, it refreshes every 5 s, and stops when the run finishes or the sheet closes.
  - **When the workflow file can't be read or parsed** (a dynamic workflow such as CodeQL's default setup, or a file that has since moved), the jobs show as a list, without lines.
- **Accessibility.** Each job is one VoiceOver element ("build, succeeded, 3 min"), in the graph's order. Return opens it.
- **Left for M11:** re-run, cancel and deployment approvals (M11 step 4), which will be buttons in this view.
- **Not built:** live log lines of a running step, since there's no public API for them, and editing workflows.

## Placement and releases

- Built right after M6, before M7, and released as v0.4.0.
- Each later milestone moves one version up: M7 is v0.5.0, and M13 is v0.11.0.
- BF-19 ships with M6, in v0.3.0.

## Steps

1. [x] GitHubAPI: a run, its jobs (paged, ETag), a job, and the workflow file at the run's commit; the detail query's checks gain their app and run.
   → verify: decoding tests from recorded responses (this repo's run, and a page of next.js's 109 jobs); the 304 path
   - Done 2026-12-03 (`feat/actions-runs`):
     - `GitHubClient.workflowRun`, `workflowJobs` (100 a page, at most 10 pages) and `workflowFile` (the file at the run's `head_sha`; nil for a dynamic workflow, a path with `..`, or a ref that isn't hex). `job(repository:id:)`, and the checks' app and run, came with BF-19.
     - `WorkflowRunTests`: a run's shape (checked live, with fake values), 109 jobs over two pages, a 304 per page that gives back the same jobs, and the workflow file with the paths it refuses.
2. [x] Workflow graph: parse a workflow's `jobs` (id, `name`, `needs`, `strategy.matrix`, `uses`) with the bundled YAML grammar, match the API's jobs to them, and lay out the columns.
   - A new module, `Workflows` (SwiftTreeSitter and its YAML grammar, both already in the package); skill `swift-app-conventions` gets its row.
   → verify: tests with this repo's `ci.yml`, a chain with fan-out and fan-in, a matrix, a called workflow, a `name:` with an expression, a job missing from the file, and an unparsable file
   - Done 2026-12-03 (`feat/actions-runs`):
     - `WorkflowFile.parse`, then `RunGraph.make`: columns by the longest `needs` chain, a matrix or a called workflow as one box, jobs missing from the file in the first column, and a plain list without the file.
     - A job's name matches its job by:
       - its exact title;
       - else the title with each `${{ }}` as a wildcard, where an expression can come out empty and ` / <called job>` can follow;
       - else the longest title followed by ` (` or ` / `.
     - `WorkflowFileTests` and `RunGraphTests` cover:
       - this repository's `ci.yml`;
       - `needs` in every form, a matrix and a call;
       - four files that don't parse;
       - fan-out and fan-in, and a group's state;
       - names with expressions, including next.js's empty one;
       - a job missing from the file, and no file at all.
3. [x] AppState: `WorkflowRunStore` loads the run, refreshes every 5 s while it runs, stops when it ends or closes, and reads the selected job's log once it's finished, cut by step.
   → verify: tests for the refresh's start and stop and for cutting a log by step; a live test on a finished public run
   - Done 2026-12-03 (`feat/actions-runs`):
     - `follow()` refreshes every 5 s until the run finishes, or until the sheet closes and cancels it. It reads the workflow file once. A job's log is read once the job has finished: the failed job's first, else the job picked.
     - Amended while implementing: step times are whole seconds, so a failed step's error came in the same second as the next steps' starts and went to them.
       - In vercel/next.js's run, the error landed in a skipped step.
       - A step now keeps its lines until the next step's first line (`##[group]Run …`, `Post job cleanup.` or `Cleaning up orphan processes`), and skipped steps get none.
       - All 22 such boundaries in a macOS job and a Linux job start with one of those lines.
     - Tests:
       - `WorkflowRunStoreTests`: a finished run's graph and its failed job's log; a running run followed through two waits to its end, with the file read once; a run without its file.
       - `JobLogTests`: lines by step, a log without step times, and a step keeping its last lines in a shared second.
     - Live (`WorkflowRunLiveTests`): next.js's run 47041554025 has 109 jobs, which make 42 nodes in 5 columns (36 groups, none unmatched). The failed job's log came in 50 sections, all in 7.1 s.
4. [x] AppUI: the run sheet (header, graph, job, steps, log), opened from Checks; snapshots in light and dark.
   → verify: snapshots of a running and a failed run; a real run on this repo's CI while a pull request builds, and on next.js's 109-job run
   - Done 2026-12-03 (`feat/actions-runs`):
     - `WorkflowRunView`, a sheet opened by Details on an Actions check. Other apps' checks still open their site. It shows:
       - **Header:** the state, the run number and attempt, the title, event and branch, and the time, counting every second.
       - **Graph:** lines run behind the cards; the selected job's lines are in the accent color and the rest fade, so they can be followed in a big run.
       - **Job panel:** the steps with their times; only steps with lines open, as on GitHub. The log opens at the failed step, else the last one, and at its end.
     - Accessibility:
       - Each job is one button ("build-and-test, running", with its time as the value).
       - A running row's spinner is hidden, since it made the row read as a busy indicator.
       - Titles say the state.
     - Snapshots:
       - `workflow-run-light` and `workflow-run-dark`: a running run with a failed job and its log;
       - `workflow-run-failed`: a finished failed run, which selects its failed job by itself;
       - `workflow-run-next-js` (live, `WorkflowRunViewLiveTests`): next.js's 42 nodes, with the failed step "Use Node.js 20.9.0" ending with its error.
     - Real run in the installed app, on this pull request's CI run #175:
       - **While it built:** "CI, running"; build-and-test and every step were buttons; the times counted each second (54 s, then 1 min 2 s eight seconds later); "The log is ready when the job finishes."
       - **Once finished:** "CI, succeeded", 6 min 39 s, nine steps. The log opened at Complete job. Build the app ended with "** BUILD SUCCEEDED **", and Post Run ran from "Post job cleanup." to its credentials clean-up.
     - next.js's run can't be opened from the app's own interface: it isn't in the inbox, and ⌘K doesn't take links. So it was rendered through the same view instead.
     - The full suite: 323 tests, zero warnings.

## Done when

- From a pull request, an Actions check opens its run's graph in the app.
- The graph shows which jobs are queued, running, finished or failed, and follows a running workflow until it ends.
- Any finished job's log, cut by step, is one click away.

## Release

- **One sheet, start to finish.** A log line was added in #100's last commit: "actions: followed a run to its end: <n> reads" when a sheet sees its run end, and "stopped following a run while it went on" when the sheet closes first.
  - With the local build, one sheet opened on this PR's CI run #177 at "CI, running, 17s". Without reopening, it then showed "CI, succeeded · 7m 8s" and the log. The app logged "actions: followed a run to its end: 77 reads".
  - Earlier attempts were closed by hand before their runs ended.
- **v0.4.0**, published 2026-12-03:
  - Tag `v0.4.0` on `b061217` (#102: version 0.4.0, build 4, and the run graph in the README). `release.yml` run 47063937604 drafted it.
  - `AnotherGitUI-0.4.0.zip`: 8,424,198 bytes, SHA-256 `5d5cd7052e045eb970732db3a245aa2aa050a20eae27976242aaa4a295503506`, CDHash `de1a266f35162fe14bee88fa362b81ef600620b7`. Signed `adhoc,runtime`, `x86_64 arm64`, no sandbox, version 0.4.0 (4).
  - **Real run of that exact app.** No open pull request had an Actions check, so throwaway PR #103 (closed unmerged, branch deleted) gave one.
    - Its CI run #181 was followed in one sheet, from "CI, running, 59s" to "CI, succeeded · 6m 28s", with the log at Complete job. The app logged "actions: followed a run to its end: 62 reads".
    - Settings › Updates read "You have the newest release, 0.4.0."
    - The icon is in the bundle (`AppIcon`).
  - The published asset's SHA-256 and CDHash equal the tested app's.
