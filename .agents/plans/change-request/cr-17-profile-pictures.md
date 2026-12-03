# CR-17: profile pictures instead of initials

Asked by the owner on 2026-12-03, with a screenshot of Setup's Accounts card: "does it make sense to add profile image here instead of just the initial? I can see the same thing in author information in the commit section". Status: open.

## Answer

Yes, in both places. Each shows the person's initial in a circle (`Monogram`), even where GitHub has their picture:

- **Setup ▸ Accounts.** The app already loads each signed-in account's picture (`GET /user`) for the toolbar and the sidebar's account sections (CR-04, CR-05). The Setup rows just don't use it.
- **A commit's author.** A commit only has a name and an email. GitHub can tell which of its users the email belongs to; the commit detail doesn't ask today.

## Change

- **Setup ▸ Accounts:** each row shows the account's picture.
- **A commit's author,** in the commit detail: the picture of the GitHub user whose email it is.
  - One GraphQL lookup gives it: the commit's `author.user.avatarUrl`, with the commit ID passed as a variable.
  - It uses the repository's own account (CR-03), and is remembered for each email while the app runs. So each author costs one request.
  - An unpushed commit can't be looked up. Its author still gets their picture if one of their pushed commits was looked up before.
- **The initial stays** while a picture loads, and when there's none: a local-only repository, a commit GitHub doesn't have, an email that isn't a GitHub user's, or no network.
  - GitHub's generic placeholder picture isn't used: the initial says more.
- Pictures load from GitHub's image server without a token, like the pull request authors' pictures already do.
- **Left out:** pictures in the commit graph's rows, blame, and file history. They'd cost a lookup per author on every page. Later, if wanted.

## Steps

1. [ ] AppUI: Setup's account rows use `Avatar` with the account's picture.
2. [ ] GitHubAPI: a commit author's picture, by one GraphQL query; nil when GitHub has no user for it.
3. [ ] AppState and AppUI: the repository store looks the picture up for the commit shown, once per email, with the repository's account. The commit header shows it with `Avatar`.

→ verify:
- Tests:
  - the query and its decoding: a user's picture, no user, an unknown commit;
  - the commit ID goes only in variables;
  - one lookup per email;
  - no lookup for a local-only repository.
- Snapshots of the Setup rows and the commit header, in light and dark, with the initial as the stand-in picture.
- A real run:
  - Setup shows every signed-in account's picture;
  - a commit by a GitHub user shows their picture;
  - a commit in a local-only repository shows the initial.

## Done when

Wherever the app knows whose account or commit it is showing, it shows their picture, and their initial otherwise.
