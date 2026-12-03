# BF-19: a check's "Log" fails with "not found"

Reported by the owner on 2026-12-03: "All the time when I pressed the `log`, it just displayed not found or some permission-related error."

## Cause

Checked on 2026-12-03 against this repository's checks:

- **Checks that aren't Actions jobs.** Every check run gets a Log button, and its ID is used as an Actions job ID. GitGuardian's check run is a GitHub App's, not a job, so `GET …/actions/jobs/{id}/logs` answers 404 "Not Found".
- **Jobs still running.** For a running job, that endpoint still answers 302, but the signed log it points to doesn't exist until the job finishes: storage answers 404 `BlobNotFound`. The sheet shows "GitHub returned HTTP 404: The log couldn't be downloaded." The finished job's log downloads (1.2 MB).
- **Permission errors: not reproduced.** A public repository the account doesn't own still answers 302. The likeliest case is an organization that requires single sign-on for the token. GitHub answers 403 with `X-GitHub-SSO`, which the sheet shows as a raw error.

## Fix

- **Log only for Actions jobs.** The detail query reads each check run's app (`checkSuite.app.slug`) and its workflow run (`checkSuite.workflowRun`). Only `github-actions` checks get Log. Other apps' checks keep Details, which opens their own site, where their results live.
- **A running job.** The sheet doesn't download anything. It says the log is ready when the job finishes, lists the job's steps with their state (`GET …/actions/jobs/{id}`), and refreshes them every 5 s until the job finishes. Then it shows the log.
- **Plain errors.**
  - An organization requiring single sign-on gets the "Authorize" link, as the inbox does.
  - A missing log says "GitHub has no log for this job."
  - A used-up rate limit says when it resets.

## Steps

1. [ ] GitHubAPI: `Check` gets `isActionsJob` and `workflowRunID`; `job(repository:id:)` reads a job's state and steps.
2. [ ] AppUI: Log only for Actions jobs. The log sheet shows a running job's steps and refreshes them; the log follows once the job finishes.

→ verify:
- Tests: an Actions check and a third-party check decoded from a recorded detail; a running job never requests its log; each error's message.
- Real run on this repository's CI: GitGuardian has no Log; a running job shows its steps, then its log; a finished job shows its log.
