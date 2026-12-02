# CR-04: show who is signed in, and optionally switch gh too

Requested by the owner on 2026-12-02: "no name or profile image to indicate the current selected profile, it would be difficult to track the current session, and perhaps it should switch the actual `gh auth switch` when we select another profile." Status: accepted.

## Problem

- The toolbar's account menu shows only a generic person icon. The login in its label is dropped by the toolbar.
- Picking an account changes only the app. gh's active account, used by `gh` in every terminal and agent, stays as it was.
- That was a deliberate roll-out 1 rule ("the app never changes the user's global state"), so switching gh too must be the user's choice.

## Change

- **Toolbar.** The account button shows the account's avatar (20 pt, round) and login.
  - The avatar comes from the account's `avatar_url` (`GET /user`). It's fetched without a token, kept in memory, and falls back to the monogram.
  - The help tag says "Showing <login> on <host>", plus "· gh's active account" when it is.
- **Menu.** Each account appears with its avatar, login and host, a checkmark on the shown one, and an "Active in gh" label on gh's active one.
- **Setting.** Settings ▸ Accounts ▸ "Also switch gh's active account when I pick one here", **off by default**.
  - When it's on, picking an account also runs `gh auth switch --hostname <host> --user <login>`.
  - The setting explains that this changes `gh` for every terminal and agent.
  - If the command fails, the app shows gh's message and keeps the in-app choice.
- **Rules.** This setting is the one exception to "the app never runs `gh auth switch`". AGENTS.md and the gh-auth skill say so.

## Steps

1. [ ] GitHubAPI `viewer()` (login, avatar URL), loaded once per account session; an `AccountAvatar` view.
2. [ ] Toolbar label, menu rows and help tag.
3. [ ] GHAuth `switchActiveAccount(host:login:)` (the `gh auth switch` arguments, no token involved), the setting, and the call from `AppModel.select` when the setting is on.

→ verify:
- Tests: the exact arguments of `gh auth switch`; it runs only when the setting is on; a failure keeps the in-app selection and reports gh's message.
- Light and dark snapshots of the account menu label.
- A real run: the avatar and login are visible. With the setting on, `gh auth status` shows the picked account active; with it off, gh's active account is unchanged.

## Done when

The window always shows which account it's using, and gh follows only when the user asked for that.
