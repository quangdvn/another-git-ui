# BF-21: adding a repository can leave the sidebar drawn wrong, then stuck

Found on 2026-12-04 in M8 step 3b's real run, not reported by the owner. Status: planned; step 1 under way.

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

## Cause (to confirm)

- A repository added while the app runs sits in the `.pending` group, below the sections, until its account is worked out (BF-18). `groupedRepositoryRows` in `RootView.swift` draws `.pending` as plain rows, and every other group as a `DisclosureGroup`, all inside one `ForEach(model.repositoryGroups)`.
- Once the account is worked out, the repository moves from the plain rows to a disclosure group's children in one update. Its identity stays the same (its `Repository`, `ForEach(…, id: \.self)`). The sidebar's outline view then reused the wrong rows: the plain row's content stayed on the next group's header.
- It didn't happen when step 3a's bare clone was added and removed, which moved from pending to Local only. Step 1 finds what makes the difference, such as a group getting its second repository, or two groups changing in one update.

## Fix

- First reproduce it on `main`'s build. Then find the smallest change that keeps the outline consistent. Candidates:
  - the outer `ForEach` holds only disclosure groups, and repositories not worked out yet get a `ForEach` of their own after it, as pinned ones have before it;
  - or a new repository joins the list only once its account is worked out, with BF-18's loading row meanwhile.
- How accounts are worked out doesn't change.

## Steps

1. [ ] Reproduce on `main`'s build. Add one repository of each kind, then remove each, and note what goes wrong when:
   - on GitHub, with an account matched;
   - on GitHub, with none;
   - local only.
   - Tried 2026-12-04, with M8 step 3's build (`main` at `0e13ac1`): the three kinds added one after another, then removed one after another, with the inbox shown. Each moved from below the sections into its own once worked out, and went away when removed. The counts were right, and nothing was drawn twice. So that order alone doesn't do it.
   - Left to try, the one difference from the first run: there, the app had been relaunched with the added repository selected, restored from the last session behind BF-18's loading row, before the second repository was added. Stashes had also been pushed in it, so it had reloaded several times.
   - Throwaway repositories for this: a clone of this repository with its origin set to `https://github.com/quangdvn/another-git-ui.git`; a blobless clone of a small public repository; and `git init` with one empty commit.
2. [ ] Fix, keeping each row's identity stable across the move.

→ verify:
- A real run: the same adds and removes, several times. After each, the sidebar draws every repository once, in its section, the headers' counts match, and selecting a row changes the content.
- A snapshot of the sidebar with a repository not worked out yet, in light and dark.
- The existing sidebar tests pass.
