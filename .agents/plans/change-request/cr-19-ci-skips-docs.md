# CR-19: pull requests that only change docs skip CI

Asked by the owner on 2026-12-03: "can we modify the CI rule so that, docs-related PR does not need to pass the build, which takes lots of time?". Status: done 2026-12-03 (`chore/ci-skips-docs`).

## Answer

- **Yes.** CI (`.github/workflows/ci.yml`) runs the package tests and builds the app on every pull request and every push to `main`. That takes about 8 minutes on GitHub's macOS runner, even when only a plan or a skill changed.
- GitHub Actions can skip a workflow when every changed file matches its `paths-ignore`.
- **Nothing requires the check.** On 2026-12-03, `main` had no branch protection and no rulesets, as the owner wants, so a skipped run doesn't hold up a merge.
  - If a required check is ever added, a skipped workflow would leave docs-only pull requests waiting for it. The skip would then have to move inside the job.

## Change

- CI skips pull requests, and pushes to `main`, whose files all match:
  - `**/*.md` (the README, AGENTS.md, plans and skills);
  - `.agents/**`;
  - `docs/**` (the README's screenshots);
  - `LICENSE`.
  - None of them goes into the build.
- A pull request that changes anything else as well (code, `project.yml`, the workflow) runs CI as before.
- The README's Contributing section and skill `xcode-build-test` say so.

## Steps

1. [x] `paths-ignore` for `pull_request` and `push`.
2. [x] README and skill `xcode-build-test`.

- Evidence:
  - The workflow parses (PyYAML): `push` (`branches: [main]`) and `pull_request` each carry the four `paths-ignore` patterns. In GitHub's globs, `**/` also matches the root, so `**/*.md` covers README.md and AGENTS.md.
  - Every docs path in the repository matches them: AGENTS.md, README.md, everything under `.agents/`, `docs/images/` and LICENSE.
  - This pull request runs CI, since it changes the workflow.
  - The first docs-only pull request after it, `docs/cr-14-released` (CR-14's release evidence and this note), started no CI run.

→ verify:
- This change's own pull request runs CI, since it changes the workflow.
- The next docs-only pull request starts no run (`gh run list --branch <branch>` is empty), and neither does its merge into `main`.

## Done when

A pull request that only changes docs, plans or skills merges without waiting for a build.
