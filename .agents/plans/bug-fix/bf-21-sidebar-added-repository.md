# BF-21: adding a repository can leave the sidebar drawn wrong, then stuck

Found on 2026-12-04 in M8 step 3b's real run, not reported by the owner. Status: fixed (`fix/sidebar-restored-selection`).

## What happened

In the installed Release build, with seven linked repositories:

1. Two repositories were added while the app ran, with Add Repository…:
   - first, a clone whose origin is this repository on GitHub over HTTPS, which went under the owner's account;
   - then a clone of a public repository that no account matched, which went under Other GitHub.
2. After the second, the sidebar drew it twice:
   - once in Other GitHub;
   - once as a row with a disclosure chevron, where "Local only" belongs, with Local only's repository nested under it.

   "Setup" was drawn over "Add Repository…".
3. Both were removed with Remove from List. The saved list no longer held them: `defaults export` showed eight repositories and no clone. But the first clone's row stayed, under its account, whose header said "1 repository".
4. From then on, selecting a sidebar row highlighted it without changing the content: the window stayed on Review requests.

A relaunch fixed everything.

## Cause (found in step 1, 2026-12-04)

- It happens at launch, every time, when the restored selection is a repository in any group after the first: a later account's group, Other GitHub or Local only. A pinned repository, or one in the first group, is drawn right. Folding the groups above it doesn't help.
- From the selected repository down, every row is drawn one row too low. The repository appears again, with a disclosure chevron, where the next group's header belongs, and Setup is drawn over the last group's header.
- At launch the groups come in one update, when BF-18's loading row gives way to them, and the restored selection is applied in that same update. The outline view behind the sidebar takes the selection before it has placed the rows above it, and its rows go out of step.
- The first report is the same bug. The clone added first went under the owner's account, the second group, and was the selection restored at the relaunch.

The first guess, below, didn't hold: adding and removing repositories alone doesn't do it (step 1).

- A repository added while the app runs sits in the `.pending` group, below the sections, until its account is worked out (BF-18). `groupedRepositoryRows` in `RootView.swift` draws `.pending` as plain rows, and every other group as a `DisclosureGroup`, all inside one `ForEach(model.repositoryGroups)`.
- Once the account is worked out, the repository moves from the plain rows to a disclosure group's children in one update. Its identity stays the same (its `Repository`, `ForEach(…, id: \.self)`). The sidebar's outline view then reused the wrong rows: the plain row's content stayed on the next group's header.
- It didn't happen when step 3a's bare clone was added and removed, which moved from pending to Local only. Step 1 finds what makes the difference, such as a group getting its second repository, or two groups changing in one update.

## Fix

- Amended after step 1: keep a selected repository out of the update that changes the sidebar's rows.
  - While the rows differ from the last settled ones, the list shows no repository selected, and ignores a change of selection. The turn after, the selection comes back, as a click would.
  - The content doesn't change meanwhile: it reads the selection itself.
  - If that isn't enough, the list gets a new identity when its rows change, so it's built again with its rows and its selection together.
- The first candidates, from the guess:
  - the outer `ForEach` holds only disclosure groups, and repositories not worked out yet get a `ForEach` of their own after it, as pinned ones have before it;
  - or a new repository joins the list only once its account is worked out, with BF-18's loading row meanwhile.
- How accounts are worked out doesn't change.

## Steps

1. [x] Reproduce on `main`'s build. Add one repository of each kind, then remove each, and note what goes wrong when:
   - on GitHub, with an account matched;
   - on GitHub, with none;
   - local only.
   - Tried 2026-12-04, with M8 step 3's build (`main` at `0e13ac1`): the three kinds added one after another, then removed one after another, with the inbox shown. Each moved from below the sections into its own once worked out, and went away when removed. The counts were right, and nothing was drawn twice. So that order alone doesn't do it.
   - Left to try, the one difference from the first run: there, the app had been relaunched with the added repository selected, restored from the last session behind BF-18's loading row, before the second repository was added. Stashes had also been pushed in it, so it had reloaded several times.
   - Throwaway repositories for this: a clone of this repository with its origin set to `https://github.com/quangdvn/another-git-ui.git`; a blobless clone of a small public repository; and `git init` with one empty commit.
   - Reproduced 2026-12-04 with M8 step 7's build, by relaunching with each repository restored as the selection (`defaults write io.github.quangdvn.AnotherGitUI place "repository:<path>"`):
     - drawn wrong every time for a repository in the second account's group, the third's, Other GitHub and a clone added at runtime, also with the first group folded;
     - drawn right for the pinned repository and both of the first group's.
     - The saved list held each repository once (`defaults export`), so only the drawing was wrong.
2. [x] Fix, keeping each row's identity stable across the move.
   - Done 2026-12-04: the list's selection is a binding that shows a repository only once the sidebar's rows have settled. The rows are a value (`SidebarRows`: grouping, pinned, groups) recorded the turn after each change; until then the list's own changes are ignored. The content reads the selection itself, so it doesn't change meanwhile.
   - `RootView.shownSelection` holds the rule. Its test fails without it.
   - Real run, the installed Release build:
     - relaunched with the selection restored in the second account's group, Other GitHub, Local only and the pinned repository: each drawn once in its section, selected, and Setup in its place;
     - clicking another repository, then an inbox section, changed the content each time;
     - a Local only repository added by a link appeared once, selected, with its history, and Remove from List took it away, leaving the rest as they were.
   - The snapshot of a repository not worked out yet is left out: the cause isn't that group, and the glitch is the outline view's, under a selection set in the same update, which an offscreen hosting view doesn't reproduce.

→ verify:
- A real run: relaunch with the selection restored in each kind of group (pinned, the first account's, a later account's, Other GitHub, Local only). Each time the sidebar draws every repository once, in its section, and selecting a row changes the content.
- Then the same adds and removes, several times, with the same checks, and the headers' counts match.
- A snapshot of the sidebar with a repository not worked out yet, in light and dark.
- The existing sidebar tests pass.
