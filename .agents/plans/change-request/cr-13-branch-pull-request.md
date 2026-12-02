# CR-13: show the branch's pull request, or help open one

Asked by the owner on 2026-12-03: "do we already have the UI when the branch is available but no PR created yet?" Status: done 2026-12-03 (`feat/branch-pull-request`).

## Answer

Not yet.
- The graph shows branches and remote branches.
- A commit's detail and blame show the pull requests that contain a commit.
- Nothing says whether a branch has a pull request, or helps to open one.

## Change

- **The checked-out branch.** In the repository header, the branch chip is followed by a pull request chip. It's looked up with the repository's account (CR-03) and shows:
  - an open or draft pull request: "#42 · Open" or "#42 · Draft", which opens it in the app;
  - otherwise, the latest merged or closed one: "#42 · Merged" or "#42 · Closed", the same way;
  - none, when the branch is on GitHub: "Create Pull Request…". It opens GitHub's compare page for the branch against the default branch, in the browser;
  - none, when the branch isn't on GitHub: "Not on GitHub", with a tooltip saying it has to be pushed first.
  - The default branch, and a detached HEAD, show no chip.
- **Branches in the graph.** A commit row's context menu offers "Open Pull Request #42" or "Create Pull Request for <branch>…" for the branches on that commit. That's for local branches with an upstream on GitHub, and for remote branches.
  - Amended while implementing: the menu is on the row rather than on each pill. The row is one VoiceOver element whose context menu items are also its actions (skill `swift-app-conventions`); a pill is a small target and isn't an element of its own. A branch and its upstream share one item.
- **Left for roll-out 2.** Creating the pull request inside the app (title, description, reviewers, draft):
  - GitHub's page does it well;
  - the app writes to GitHub only where a plan says so.
- **Kept fresh.** The lookup runs when the repository loads, on Refresh (⌘R) and after a branch switch (CR-09). Its answers are kept per branch, so a lookup that fails leaves the last ones in place.
  - Amended while implementing: GraphQL requests are POSTs and get no ETags. One query covers up to 50 branches for 1 point (measured: 44 branches, 1 point), so a lookup per load costs little.
- **Opening in the app** uses the repository's own account (CR-03), like the lookup. The toolbar's account might not see a private repository of another account. If the app can't open the pull request, GitHub opens it in the browser.
- **Which branches.** The header chip is for HEAD, looked up under its upstream's name when it tracks a branch of the GitHub remote. The graph's menu covers the branches in the history loaded at that point. Branches of other remotes belong to other repositories and get no item.

## Steps

1. [x] GitHubAPI: a head branch's latest pull request.
   - The query is `repository.pullRequests(headRefName:, states: [OPEN, MERGED, CLOSED], first: 5, orderBy: UPDATED_AT DESC)`.
   - It keeps only pull requests from this repository, not forks, and prefers an open one.
   - It also fetches the repository's default branch.
2. [x] AppState: the repository store looks the pull request up for HEAD after each load, with the repository's account.
3. [x] AppUI:
   - the header chip, and the branch pills' context menu items;
   - Create opens `https://<host>/<owner>/<repo>/compare/<base>...<branch>?expand=1`.

→ verify:
- Tests:
  - the query and its decoding: open, merged, a fork's pull request skipped, none;
  - the compare URL for branch names with slashes and characters that need escaping.
- A real run on this repository:
  - a branch with an open pull request shows "#n · Open" and opens it;
  - a pushed branch without one offers Create Pull Request…, which opens the compare page;
  - `main` shows no chip.

- Evidence:
  - Tests:
    - `BranchPullRequestsTests`: an open pull request wins over a closed one, a fork's pull request reusing the name is skipped, branch names appear only in variables, and branches go 50 to a query;
    - `compareURLsEscapeBranchNames`: slashes kept; `#`, `%` and non-ASCII letters escaped;
    - store tests: HEAD looked up under its upstream's name; the graph's Create and pull request items; nothing for another remote's branch or the default branch; "Not on GitHub" for an unpushed branch;
    - `aRowOffersOneItemPerPullRequest`;
    - `pullRequestChipsRenderInLightAndDark`.
  - A real run of the installed build on this repository (Computer Use), 2026-12-03:
    - **Pushed, no pull request yet.** On `feat/branch-pull-request`, pushed before its pull request was opened, the chip read "Create Pull Request…". Clicking it opened GitHub's "Comparing main...feat/branch-pull-request" page in the browser. The log said `pull requests: looked up 9 branches`, for 1 point.
    - **Open pull request.** After #61 was opened, Refresh turned the chip into "#61 · Open". Clicking it opened #61 in the app, and the log said `pull requests: opened one from a repository`.
    - **Graph.** The context menu of the `origin/feat/switch-branches` row offered "Open Pull Request #60", which opened #60 in the app.
    - **Default branch.** On a throwaway clone whose origin is this repository, `feat/switch-branches` showed "#60 · Open". After switching to `main` (CR-09) there was no chip.
  - Seen in the run: the context menu's accessibility tree also lists an untitled item with the same frame as the real one. The menu is one row tall, so it isn't drawn. It's the same kind of item as QA F13's, for BF-14.

## Done when

For the branch you're on, the app always says whether it has a pull request, and opening one is a click away.
