# CR-05: sidebar sections, collapsible account groups and a stable order

Requested by the owner on 2026-12-02: "can we minimize, maximize the list of repo for each account with the arrow, also I think the selected account should be slightly highlighted (Perhaps from grey color to white color in dark mode) in left menu, we don't need to sort automatically once changed", and "How about some text to separate 3 sections on the left menu, how do you think?" Status: done 2026-12-03 (`feat/sidebar-sections`).

## Problem

- **No collapsing.** Account groups can't be folded away, so a long list of repositories pushes Setup off screen.
- **Groups move.** The shown account's group jumps to the top whenever the toolbar account changes, so rows move under the pointer.
- **No marker.** Nothing marks which group belongs to the shown account.
- **Unclear structure.** Only "Inbox" has a title. The account headers (avatar and login) read as top-level sections, and Setup sits on its own.

## Change

- **Three titled sections:** "Inbox", "Repositories" and "GitHub CLI" (Setup).
  - Answering the owner's question: titles help. With "Repositories" above them, the account headers read as groups of repositories rather than top-level sections.
  - The third title says what Setup is about: gh and its accounts.
- **Collapsible groups.**
  - Under Repositories, each group (each account, Other GitHub, Local only) is a row with a disclosure arrow, and its repositories are nested under it.
  - Clicking the arrow folds the group or unfolds it.
  - Folded groups stay folded after a relaunch.
  - Before detection has run, repositories are listed without groups.
- **Highlight.** The shown account's group label uses the primary text colour (white in dark mode). The other groups use the secondary colour (grey).
- **Stable order.**
  - Account groups are ordered by login, then host, then Other GitHub and Local only.
  - They never move when the toolbar account or gh's active account changes.
  - Inside a group, repositories keep their saved order; CR-07 lets the user change it.

## Steps

1. [x] `AppModel.repositoryGroups` orders the account groups by login and host instead of putting the shown account first.
2. [x] Sidebar:
   - the three section titles;
   - a disclosure row per group, with the folded groups saved (`SettingsKey.collapsedRepositoryGroups`);
   - the highlight on the shown account's label.
3. [x] Accessibility: a group row reads "<login>, <n> repositories" with its expanded or collapsed state, and VoiceOver can fold and unfold it.

→ verify:
- Tests:
  - Changing the shown account doesn't reorder the groups.
  - Folded groups are saved and restored.
- Real run (Computer Use):
  - Folding a group hides its repositories, and the group stays folded after a relaunch.
  - Switching the toolbar account leaves the order as it was and moves the highlight.

- Done 2026-12-03:
  - gh lists each host's active account first, so the toolbar menu and Setup reordered too. `GhAccount.decodeStatus` now sorts each host's accounts by login, which gives the menu, Setup and the sidebar one fixed order.
  - `account(forHost:)` prefers gh's active account on that host. It used to rely on gh's order for that.
  - Folded groups are saved by `RepositoriesStore` (`collapsedRepositoryGroups`).
  - Group labels are single accessibility elements: "<login>, 2 repositories, shown in the toolbar".
- Real run of the installed Release build (Computer Use):
  - The sidebar shows the three titles and each group with a disclosure arrow.
  - Folding quangdvn-lx hid its rows and saved `account:github.com/quangdvn-lx`; the group was still folded after a relaunch.
  - Switching the toolbar account from quangdvn to quangdvn-lx and back left the order as it was and moved "shown in the toolbar". The menu lists the accounts alphabetically, with "· active in gh" in place.
- Tests that fail without the change: `RepositoryAccountsTests.sidebarGroupsKeepTheirOrderWhenTheShownAccountChanges` and `GhAccountTests.listsEachHostsAccountsInAFixedOrder`. Also new: `RepositoriesStoreTests.remembersFoldedGroups`.

## Done when

Groups stay where they are, the shown account's group stands out, and any group can be folded away.
