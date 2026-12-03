# M10: stacked pull requests (DRAFT)

Goal: show GitHub's native stacks wherever a pull request or branch appears, review one layer at a time, and land a stack from the app.
Branches: `feat/stack-read`, `feat/stack-review`, `feat/stack-graph`, `feat/stack-land`. Skills: `github-api`, `git-cli`. Needs M6's host features and async merge, and M7's focus.

## Why now

- **Adoption.** GitHub's stacked PRs entered preview on 2026-07-30, had 264k+ users by September, and went GA on 2026-10-06 ([GA](https://github.blog/changelog/2026-10-06-stacked-pull-requests-generally-available/)). The HN thread reached 783 points ("break them up into human-reviewable chunks"). Cursor bought Graphite.
- **API.**
  - REST: `GET/POST /repos/{o}/{r}/stacks`, and a `stack` object on pull requests. The list endpoint returned 200 with a gh token (checked 2026-12-02).
  - GraphQL, read-only: `PullRequest.stack` (`size`, `baseRefName`, `entries`) and `PullRequest.stackEntry` (`position`), checked 2026-12-03.
  - A stack lands only through `merge-async` ([API docs](https://docs.github.com/en/pull-requests/reference/stacked-pull-requests-apis-and-webhooks)).
- **Rivals.** GitLens groups a stack's PRs, shows each layer's position on its branch pills, and merges stack-aware ([README](https://github.com/gitkraken/vscode-gitlens#readme)). GitKraken 12.6, GitButler 0.22 and Nori Pro have stacks too. GitHub Desktop, Fork and lazygit don't.

## Steps

1. [ ] Read stacks. The detail query asks for `stack { size baseRefName entries(first: 50) { nodes { position pullRequest { number title state reviewDecision } } } }` and `stackEntry { position }`, behind `HostFeatures.stacks` (M6).
   → verify: a decoding test from a recorded stack; a GHES fake shows none
2. [ ] Stack rail.
   - In the inbox and Up Next (M9), a stack's PRs sit together, marked "2 of 4", and collapse into one row.
   - In a PR's detail, a vertical rail lists the layers with each one's state, review and checks. Selecting a layer opens it.
   → verify: snapshots, light and dark; a real run on a throwaway stack in this repo
3. [ ] Layer-only diff. Files shows only this layer's changes (its base is the layer below), as GitHub does by default for stacks. A switch shows the whole stack.
   → verify: tests that each layer's files exclude the lower layers; live on the throwaway stack
4. [ ] Stacks in the graph.
   - In a linked clone, the branch pills of a stack's PRs show their position ("2 of 4").
   - A "Focus on this stack" scope (M7 step 3) shows only the stack's branches, base first.
   - "Restack needed" shows when a lower branch has moved past the base of the layer above.
   → verify: a GitEngine fixture with three stacked branches, before and after the bottom one moves
5. [ ] Land a stack. "Merge stack…" lands the bottom-most ready layers through `merge-async`, shows each layer's progress, and stops at the first layer that isn't ready, with GitHub's reason.
   → verify: live on a throwaway three-layer stack in this repo; the merge commits reach `main` in order

## Done when

- A three-layer stack in this repo can be reviewed layer by layer and landed in one action.
- The graph shows which branches form the stack, and when it needs a restack.
- A host without stacks shows plain pull requests, with no errors.

## Out of scope

Creating or restacking branches. `gh stack`, git-town and GitButler do that; the app reads and lands.

## Open questions

- Do the teams the owner works with use GitHub's stacks? If so, this milestone moves before M9 (overview decision 4).
- Should "Merge stack…" use the merge queue when the base branch requires one (M11 step 3)?
