# CR-13: show the branch's pull request, or help open one

Asked by the owner on 2026-12-03: "do we already have the UI when the branch is available but no PR created yet?" Status: open.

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
- **Branches in the graph.** A branch pill's context menu offers "Open Pull Request #42" or "Create Pull Request…". That's for local branches with an upstream on GitHub, and for remote branches.
- **Left for roll-out 2.** Creating the pull request inside the app (title, description, reviewers, draft):
  - GitHub's page does it well;
  - the app writes to GitHub only where a plan says so.
- **Kept fresh.** The lookup runs when the repository loads and after a branch switch (CR-09). It's cached per branch, with ETags.

## Steps

1. [ ] GitHubAPI: a head branch's latest pull request.
   - The query is `repository.pullRequests(headRefName:, states: [OPEN, MERGED, CLOSED], first: 5, orderBy: UPDATED_AT DESC)`.
   - It keeps only pull requests from this repository, not forks, and prefers an open one.
   - It also fetches the repository's default branch.
2. [ ] AppState: the repository store looks the pull request up for HEAD after each load, with the repository's account.
3. [ ] AppUI:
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

## Done when

For the branch you're on, the app always says whether it has a pull request, and opening one is a click away.
