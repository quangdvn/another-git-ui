# CR-20: GitHub Actions runs in the app

Requested by the owner on 2026-12-03: "`details` redirects us to the web browser, would that be possible to build the details in-app? let say a DAG and user can observe what is the entire graph, which stage is running, completed, pending, error etc. All inside the app? Check the feasibilities and capabilities, if possible then let's roll-out."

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

1. [ ] GitHubAPI: a run, its jobs (paged, ETag), a job, and the workflow file at the run's commit; the detail query's checks gain their app and run.
   → verify: decoding tests from recorded responses (this repo's run, and a page of next.js's 109 jobs); the 304 path
2. [ ] Workflow graph: parse a workflow's `jobs` (id, `name`, `needs`, `strategy.matrix`, `uses`) with the bundled YAML grammar, match the API's jobs to them, and lay out the columns.
   - A new module, `Workflows` (SwiftTreeSitter and its YAML grammar, both already in the package); skill `swift-app-conventions` gets its row.
   → verify: tests with this repo's `ci.yml`, a chain with fan-out and fan-in, a matrix, a called workflow, a `name:` with an expression, a job missing from the file, and an unparsable file
3. [ ] AppState: `WorkflowRunStore` loads the run, refreshes every 5 s while it runs, stops when it ends or closes, and reads the selected job's log once it's finished, cut by step.
   → verify: tests for the refresh's start and stop and for cutting a log by step; a live test on a finished public run
4. [ ] AppUI: the run sheet (header, graph, job, steps, log), opened from Checks; snapshots in light and dark.
   → verify: snapshots of a running and a failed run; a real run on this repo's CI while a pull request builds, and on next.js's 109-job run

## Done when

- From a pull request, an Actions check opens its run's graph in the app.
- The graph shows which jobs are queued, running, finished or failed, and follows a running workflow until it ends.
- Any finished job's log, cut by step, is one click away.
