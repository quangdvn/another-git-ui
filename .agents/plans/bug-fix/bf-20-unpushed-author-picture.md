# BF-20: an unpushed commit shows its author's initial

Reported by the owner on 2026-12-03: "do you feel weird that in the pin repo, still initial is being displayed inside the commit". Their screenshot showed this repository's commit `24bd5c4` with "Đ" where CR-17 shows the author's picture. Status: fixed 2026-12-03 (`fix/unpushed-author-picture`).

## Cause

- CR-17 asks GitHub for a commit's author through the commit itself (`object(oid:)`), and remembers the answer for the author's email while the app runs.
- `24bd5c4` was on a branch that wasn't pushed yet; the header said "Not on GitHub". GitHub doesn't have such a commit, so it answers "unknown commit". That isn't remembered, and the detail shows the initial.
- The same author's pushed commits have a picture. They answer only if one of them was asked about first, and an open detail doesn't ask again after a push.

## Fix

- When GitHub doesn't have the commit, the store asks about the author's newest commit on the GitHub remote's branches. That commit is on GitHub.
  - It's found with `git log -1 --fixed-strings --regexp-ignore-case --author=<email> --remotes=<remote>`.
  - The email goes in angle brackets, so `1234+octo@…` doesn't match `123+octo@…`, and `--fixed-strings` keeps `+` and `.` literal (checked 2026-12-03).
- The answer is remembered for the email as before: a picture, or none when GitHub has the commit but no user with that email.
- An author with no commit on the remote keeps the initial.

## Steps

1. [x] GitEngine: `newestCommit(byEmail:onRemote:in:)`. AppState: `RepositoryStore.authorAvatar(of:)` asks about that commit when GitHub doesn't have the one shown.
   → verify:
   - a GitEngine test on a fixture: an email with `+`, another case, a similar email, and no remote;
   - store tests: an unpushed commit gets the picture through the remote's commit, with one more lookup; an author without a commit on the remote stays without one;
   - a real run: a local, unpushed commit in this repository shows the author's picture.

Done 2026-12-03 (`fix/unpushed-author-picture`):
- `Git.newestCommit(byEmail:onRemote:in:)`, and `RepositoryStore.authorAvatar(of:)` asking about that commit when GitHub answers "unknown commit". The answer is remembered per email, so the second unpushed commit by the same author asks nothing.
- Tests:
  - `NewestCommitByEmailTests` on a fixture: an email with `+` in another case, a similar email (`1234+…` against `123+…`), an unknown email, and another remote.
  - `anUnpushedCommitGetsItsAuthorsPictureFromAPushedOne`: two lookups for the first unpushed commit, none for the second.
  - The CR-17 test, whose fake finds no commit on the remote, still keeps the initial for a commit GitHub doesn't have.
  - The full suite: 342 tests, zero warnings.
- Real run in the installed app: a throwaway local commit on a branch that was never pushed ("Not on GitHub" in the header) opened with the author's picture in its detail. The branch was deleted afterwards.
