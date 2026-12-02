# CR-03: each repository knows its account

Requested by the owner on 2026-12-02: "separate which repo belongs to which existing git profile; can we check the .git folder to know which profile is available in that repo? How about when we can't detect it? Maybe some highlights to indicate which." Status: done 2026-12-02 (`feat/repository-accounts`); checked in a real run on 2026-12-03.

## Problem

- Every GitHub call for a linked repository uses the account *shown* in the toolbar: pull requests for commits, blame-with-PR, remote history and PR check-out.
- The owner's machine has several gh accounts on github.com, and each one sees different private repositories. So a repository that only another account can see gets 404s, and its commits never show their pull requests.
- The sidebar gives no hint which account a repository belongs to.

## What a clone tells us (checked on the owner's machine, 2026-12-02)

- **`.git/config`** gives the remote URL and maybe a local `user.email`. The email isn't reliable: most clones inherit the global one.
- **SSH remotes** usually use a host alias (`git@work-github:owner/name.git`). `ssh -G <alias>` (no connection) gives the real host, which we already use, and the `identityfile`s. The `.pub` next to an identity file matches exactly one account's key list.
  - Each account must read **its own** keys (`GET /user/keys` with its token). An enterprise-managed account's keys can't be seen by other accounts.
- **Access:** `GET /repos/{owner}/{name}` with each account's token says who can see the repository and with what permission. Public repositories are visible to everyone, so access alone can't decide.
- **No remote, or not GitHub:** nothing to detect.

## Detection, first match wins

1. **Pinned by the user** (context menu ▸ Account ▸ …), saved per repository path.
2. **SSH key:** the first identity file of the remote's host whose public key is in exactly one account's keys.
3. **HTTPS user:** `https://<login>@host/…` names a signed-in account.
4. **Access:** exactly one account can see the repository. If several can, the only one with push access wins, then the account whose login is the owner.
5. **Owner:** the repository's owner is an account login.
6. Otherwise **unknown**: GitHub calls use the shown account, as today.

Detection runs in AppState, after the accounts load and when a repository is added. Results stay in memory; only pins are saved. Keys are fetched once per account per launch. Access is probed only when no key matches.

## UI

- **Sidebar.** Repositories are grouped by account, with each group header showing the account's avatar and login:
  - the shown account's group comes first;
  - repositories with an unknown account go under "Other"; local-only repositories go under "Local only".
- **Repository header.** An account chip with the avatar and login, plus how the account was found in its help tag, for example "Matched SSH key id_ed25519_personal". An unknown repository shows "Account unknown" with a menu to pick one.
- **Context menu:** Account ▸ each account, or "Detect Automatically".

## Steps

1. [x] GitEngine: `RepositoryInfo` keeps each SSH remote's identity files (paths only, never the URL) from the same `ssh -G` call.
2. [x] GitHubAPI: `GitHubClient.userKeys()` and `repositoryAccess(owner:name:)`.
3. [x] AppState: a `RepositoryAccounts` store (detection, pins, results), and repository GitHub calls routed through the repository's account.
4. [x] AppUI: sidebar groups, the header chip, and the context menu.

→ verify:
- Detection tests for each rule and for ties.
- A routing test: a commit lookup uses the detected account's client, not the shown one.
- A real run with the owner's clones from several accounts: groups match the ground truth (SSH key and access probe), and commits in a repository only another account can see show their pull requests.

- Done 2026-12-02:
  - `Remote` now has `identityFiles` (paths from the same `ssh -G` call) and `httpsUser`. That field holds only text that looks like a login: never `user:password`, `ghp_…`/`github_pat_…` or long strings.
  - `GitHubClient.userKeys()` reads key bodies with each account's own token; `repositoryAccess(owner:name:)` returns `.push`, `.read`, or `.none` on 404, 403 or SSO.
  - `RepositoryAccounts.decide` applies the rules in order: pin, SSH key, HTTPS login, the only reader, the only pusher, the owner, else unknown.
  - Detection runs after each check and when a repository is added, one repository at a time. Keys and access answers are cached per launch. A pin re-detects only that repository, and an open history whose account changed reloads.
  - `AppModel.client(for:host:)` routes each repository's pull-request lookups.
  - The sidebar shows one section per account (avatar and login, shown account first), then "Other GitHub", "Local only", and "Repositories" until detection has run.
  - The header chip shows how the account was found in its help tag, with a menu to pick one. The row context menu has Account ▸ each account / Detect Automatically.
- Evidence: `RepositoryAccountsTests` (rule order and ties, including accounts with no access not counting as readers; no access probe once a key matches; local only; reading `.pub`; lookups using the repository's own account token while another account is shown; group order), `GitEngineTests` (identity files from `ssh -G`, login-only HTTPS users), `GitHubClientTests` (keys, push, read, 404).
- Real run of the installed build (Computer Use), 2026-12-03, with the owner's clones from three accounts:
  - the sidebar's groups match the ground truth: each account's group holds the clones whose SSH alias key is on that account; a clone on GitHub's default key, whose public key is on no account, is under Other GitHub; a clone without a remote is under Local only;
  - Blame in a private repository only a work account can see, while the toolbar shows the personal account, gave pull requests for 39 of its 44 commits (`blame: pull requests for 39 of 44 commits`), shown in the gutter.

## Done when

Every linked GitHub repository either shows the account it belongs to, and that account is used for its GitHub calls, or says it's unknown and lets the user pick.
