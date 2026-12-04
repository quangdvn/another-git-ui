---
name: gh-auth
description: Use when implementing, testing or debugging how the app finds the GitHub CLI, lists signed-in accounts, and obtains or refreshes access tokens from gh (GHAuth module, setup-check screen, account switcher, HTTP 401 handling).
---

# gh-auth: reuse the user's GitHub CLI login

Verified on macOS 27.2 with gh 2.106.0 (two github.com accounts, tokens stored in the keyring).

## Contract

1. **Locate gh.** Apps launched from Finder or the Dock get launchd's PATH (`/usr/bin:/bin:/usr/sbin:/sbin`). It has no Homebrew, so `gh` is not found by name.
   - Try in order: the path saved in Settings, then `$SHELL -lc 'command -v gh'` (login shell, ~200 ms, once per launch, 3 s timeout), then `/opt/homebrew/bin/gh`, `/usr/local/bin/gh` and `/opt/local/bin/gh`. If `$SHELL` is unset, use the account's shell from `getpwuid` (verified under `env -i`).
   - Cache the absolute path. If launching it fails, resolve it again once.
2. **List accounts** with `gh auth status --json hosts`. With `--json` the exit code is 0 even when an account has problems, so read each account's `state`.
   ```json
   {"hosts":{"github.com":[{"host":"github.com","login":"octocat","active":true,"state":"success",
     "tokenSource":"keyring","scopes":"gist, read:org, repo","gitProtocol":"ssh"}]}}
   ```
   - The output never contains tokens.
   - `scopes` is a single string separated by `", "`.
   - Every account is listed, not only the active one.
   - Verified 2026-12-01 (gh 2.106.0):
     - It validates every token online, so it takes ~1.1 s.
     - A bad token gives `"state":"error"` with `"error":"HTTP 401: Bad credentials (…)"` and no `scopes` key.
     - No accounts gives `{"hosts":{}}`, exit 0, and a notice on stderr.
     - `tokenSource` can be a hosts-file path instead of `keyring`.
     - Old gh fails with `unknown flag: --json`.
3. **Read a token** with `gh auth token -h <host> -u <login>`; it prints to stdout. This works for inactive accounts too (~170–230 ms). For expiring credentials (`gh auth login --expiring`, gh ≥ 2.103), gh refreshes a token within 10 minutes of its expiry before printing it; `--no-refresh` skips that. `auth status --json` has no expiry field, so read the token again rather than keeping it long.
4. **Keep tokens in memory only**, in an `actor` keyed by host+login. On HTTP 401:
   - Drop the cached token, read it again once, and retry the request once.
   - If it is still 401, show "Run `gh auth login -h <host>`".
5. **React to terminal login, logout or switch** by watching the gh config dir: `$GH_CONFIG_DIR`, else `$XDG_CONFIG_HOME/gh`, else `~/.config/gh`. gh replaces `hosts.yml` rather than editing it, so watch the directory, debounce ~300 ms, then repeat step 2.

## Child-process environment

- Start from the app's environment and prepend the gh directory to `PATH`. Set `GH_PROMPT_DISABLED=1`, `GH_NO_UPDATE_NOTIFIER=1`, `GH_NO_EXTENSION_UPDATE_NOTIFIER=1`, `NO_COLOR=1` and `GH_TELEMETRY=0`.
- Remove `GH_TOKEN`, `GITHUB_TOKEN`, `GH_ENTERPRISE_TOKEN`, `GITHUB_ENTERPRISE_TOKEN` and `GH_HOST`. Tokens in the environment override stored accounts, so every account would return the same token.
- Use a 5 s timeout and capture stderr for error messages. Never put a token in argv or a log.

## Never

- Read gh's Keychain item directly. gh writes it through `/usr/bin/security`, so the Keychain trusts that tool, not this app: reading it triggers a password prompt, and the item format is internal to gh.
- Parse `hosts.yml` for tokens.
- Run `gh auth login|logout|refresh|setup-git` from the app. These change the user's state.
- Run `gh auth switch` unless Settings ▸ Accounts ▸ "Also switch gh's active account" is on (`switchGhAccount`, off by default, CR-04). Then `AppModel.select` runs `gh auth switch --hostname <host> --user <login>` only when the picked account isn't already gh's active one. A failure keeps the in-app choice and shows gh's message. The config watcher then re-checks the accounts.
- An account's own SSH keys need its own token (`GET /user/keys`). Enterprise-managed accounts hide their keys from other accounts (`GET /users/<login>/keys` returns none), verified 2026-12-02.

## User-facing errors (tell the user what to run)

| Condition | Message |
|---|---|
| gh not found | Install GitHub CLI: `brew install gh` (or choose its path in Settings) |
| no accounts | `gh auth login` |
| `state` ≠ `success` | `gh auth status` shows details; usually `gh auth login -h <host>` |
| missing scope (`repo`, `read:org`) | `gh auth refresh -h <host> -s <scope>` (the user runs it) |
| `--json` or `-u` unsupported (old gh) | `brew upgrade gh` |

## Testing

- Put process launching behind `CommandRunner`. Test parsing against recorded JSON fixtures with fake logins and placeholder tokens (`gho_TEST`).
- Opt-in live smoke test (`AGUI_LIVE=1`): reproduce Finder launch conditions with `env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$HOME" …`. Print only the token prefix and length, never the token.
