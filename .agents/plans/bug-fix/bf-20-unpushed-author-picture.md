# BF-20: an unpushed commit shows its author's initial

Reported by the owner on 2026-12-03: "do you feel weird that in the pin repo, still initial is being displayed inside the commit". Their screenshot showed this repository's commit `24bd5c4` with "Đ" where CR-17 shows the author's picture. Status: planned.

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

1. [ ] GitEngine: `newestCommit(byEmail:onRemote:in:)`. AppState: `RepositoryStore.authorAvatar(of:)` asks about that commit when GitHub doesn't have the one shown.
   → verify:
   - a GitEngine test on a fixture: an email with `+`, another case, a similar email, and no remote;
   - store tests: an unpushed commit gets the picture through the remote's commit, with one more lookup; an author without a commit on the remote stays without one;
   - a real run: a local, unpushed commit in this repository shows the author's picture.
