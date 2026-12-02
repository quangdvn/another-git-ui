# M8: stacked pull requests (DRAFT)

Goal: show GitHub's native stacks wherever a pull request appears, review one layer at a time, and land a stack from the app.
Branches: `feat/stack-read`, `feat/stack-review`, `feat/stack-land`. Skills: `github-api`, `git-cli`. Needs M6's host features and async merge.

## Why now

- **Adoption.** GitHub stacked PRs entered preview on 2026-07-30, had 264k+ users by September, and went GA on 2026-10-06 ([GA](https://github.blog/changelog/2026-10-06-stacked-pull-requests-generally-available/)). The HN thread reached 783 points ("break them up into human-reviewable chunks"). Cursor bought Graphite.
- **API.** REST `GET/POST /repos/{o}/{r}/stacks`, a `stack` object on pull requests, and read-only GraphQL `PullRequest.stack`/`stackEntry`. Landing is only through `merge-async` ([API docs](https://docs.github.com/en/pull-requests/reference/stacked-pull-requests-apis-and-webhooks)). The list endpoint returned 200 with a gh token (checked 2026-12-02).
- **Rivals.** GitLens 19.0, GitKraken 12.6, GitButler 0.22 and Nori Pro have stacks. GitHub Desktop, Fork and lazygit don't.

## Steps

1. [ ] Read stacks: GraphQL `stack { entries { pullRequest { number title state reviewDecision } position } }` on the detail query, behind `HostFeatures.stacks`.
   → verify: decoding test from a recorded stack; GHES fake shows none
2. [ ] Stack rail: in the inbox, PRs of one stack sit together with "2 of 4", collapsible. In the PR detail, a vertical rail lists the layers with each one's state, review and checks, and selects one.
   → verify: snapshots light/dark; real run on a throwaway stack in this repo
3. [ ] Layer-only diff: Files shows only this layer's changes (base = the layer below), which is GitHub's default for stacks. A toggle shows the whole stack.
   → verify: tests that each layer's files exclude lower layers; live
4. [ ] Local stack view: in a linked clone, branches that form a stack (by PR base) are drawn as one lane group in the commit graph, with "restack needed" when a lower branch moved.
   → verify: GitEngine fixture with three stacked branches
5. [ ] Land a stack: "Merge stack…" lands the bottom-most ready layers through `merge-async`, shows each layer's progress, and stops at the first layer that isn't ready, with GitHub's reason.
   → verify: live on a throwaway three-layer stack in this repo; the merge commits are on `main` in order

## Done when

A three-layer stack in this repo can be reviewed layer by layer and landed in one action. A host without stacks shows plain pull requests with no errors.

## Out of scope

Creating or restacking branches. Leave that to `gh stack`, git-town or GitButler; the app reads and lands.

## Open questions

- Should "Merge stack…" also offer the merge queue when the base branch requires it, or leave that to M9?
