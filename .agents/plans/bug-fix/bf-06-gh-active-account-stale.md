# BF-06: the toolbar and Setup keep showing gh's previous active account

Reported by the owner on 2026-12-02, with a screenshot. Status: fixed 2026-12-03 (`fix/gh-active-account`).

## Symptom

- Settings ▸ Accounts ▸ "Also switch gh's active account" was on, and the owner picked another account in the toolbar.
- gh did switch: `gh auth status` shows the picked account active. The owner confirms that the switch itself is correct.
- The account menu still marked the previously active account "· active in gh", and Setup still showed "Active in gh" on it. Only the sidebar changed.
- Switches, logins and logouts made in a terminal don't show up either, until "Check Again".
- Worse, found while writing the test: switching back to the first account runs no `gh auth switch`, because the app still takes that account for gh's active one. Picking A, then B, then A again leaves gh on B while the app shows A.

## Cause

- `AppModel.select` runs `gh auth switch` and then only refreshes the inbox. Updating the accounts is left to the gh config watcher.
- The watcher only sees changes to gh's config directory, because it assumes gh replaces `hosts.yml`. gh 2.106 rewrites `hosts.yml` in place. On this Mac:
  - `hosts.yml` changed at 2026-12-02 23:44, but the directory's mtime is still 2026-05-08;
  - the log has three "switched gh's active account" lines and no "gh config changed" line.

  So the watcher never fires.

## Steps

1. [x] After a successful switch, the app marks the picked account as gh's active one on its host, at once. This covers both the accounts shown in the toolbar menu and the setup report shown on Setup.
2. [x] The watcher also watches `hosts.yml` itself: writes, size and attribute changes, deletes and renames. It re-opens the file when gh replaces or recreates it, and keeps watching the directory for when the file first appears.

→ verify:
- Tests:
  - A switch marks the picked account active and the previous one inactive, in both places.
  - The watcher yields when `hosts.yml` is rewritten in place. This test fails before the fix.
- Real run:
  - With the setting on, picking another account updates the menu's "· active in gh" and Setup's "Active in gh" right away, and switching back restores them.
  - `touch ~/.config/gh/hosts.yml` logs "gh config changed".

- Done 2026-12-03:
  - `[GhAccount].markActive` holds the rule: one active account per host. `AccountsStore` and `SetupCheckStore` apply it after a successful switch.
  - The watcher's `Watch` follows `hosts.yml` by inode, as well as the directory.
- Real run of the installed Release build:
  - `touch ~/.config/gh/hosts.yml` logged "gh config changed", then a new setup check. Before the fix, the log never had that line.
  - Picking another account in the toolbar (Computer Use) at once showed "Showing <account> · gh's active account", and `gh auth status` agreed.
  - Picking quangdvn again switched gh back: the log shows a second "switched gh's active account". Setup showed "Active in gh" on quangdvn.
- Tests that fail without the fix: `AccountSwitchTests.whenOnGhSwitchesToo` and `GhConfigWatcherTests.rewritingHostsInPlaceYieldsAlsoAfterAReplace`.

## Done when

The menu and Setup always name gh's real active account, whether it was switched in the app or in a terminal.
