# BF-04: Merge is offered on pull requests the account can't merge

Found on 2026-12-02 in the unified log of the owner's real use. Status: fixed 2026-12-02 (`fix/merge-permission`).

## Evidence

- `pull-request: merge … failed` appears 5 times between 21:27 and 21:28. These were three of the owner's own pull requests into other people's repositories (82, 1 and 1 files), tried as squash, merge and rebase.
- GraphQL reports the account's `viewerPermission` on those repositories as `READ`.

## Cause

- `PullRequestDetailView` shows "Merge…" when `viewerCanUpdate` is true, on the assumption that this means write access.
- GitHub also sets `viewerCanUpdate` for the pull request's author, who can edit its title and body, whatever their permission on the base repository.

## Steps

1. [x] Query `repository { viewerPermission }` too, and show Merge only for `WRITE`, `MAINTAIN` or `ADMIN`.
2. [x] Merge sheet: while the state is `BLOCKED`, Confirm stays disabled unless `viewerCanMergeAsAdmin`. In that case the sheet says the merge will bypass the branch's rules.
3. [x] If a merge still fails, GitHub's message stays in the sheet. It already does; keep it.

→ verify: a decoding test for `viewerPermission`; tests of when Merge shows (an author with `READ` doesn't see it, `WRITE` does); a real run on one of those pull requests shows no Merge button.
   - Verified 2026-12-02:
     - `PullRequestDetailTests`: an author with `READ` and `viewerCanUpdate` gets neither `viewerCanMerge` nor `canMergeNow`. An admin gets both while `BLOCKED`, but not while `DIRTY`.
     - Live (`AGUI_LIVE=1`): cli/cli#15178 decodes as `READ` with no merge.
     - On GitHub, the two pull requests whose merges failed in the log return `viewerCanUpdate=true viewerPermission=READ`, so Merge is now hidden. The owner's own repository returns `ADMIN`, so Merge still shows there.
     - The sheet's logic is `PullRequestDetail.canMergeNow`. Its state note gains a warning line when an admin would bypass the rules.

## Done when

The app never offers a merge that GitHub will refuse for lack of permission. A blocked merge says why before anyone tries it.
