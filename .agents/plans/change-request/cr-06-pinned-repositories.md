# CR-06: pin repositories to the top of the sidebar

Requested by the owner on 2026-12-02: "When hover over the repo row, I want to have a pin icon displayed, and pinned repo will appear on top of the repo list section". Status: done 2026-12-03 (`feat/pinned-repositories`).

## Change

- **Pinning.**
  - Hovering a repository row shows a pin button at its trailing edge, and clicking it pins the repository.
  - "Pin" and "Unpin" are also in the row's context menu, for the keyboard and VoiceOver.
- **Where pinned repositories appear.**
  - They come first in the Repositories section (CR-05), above the account groups, in the order they were pinned.
  - They leave their group, so no repository is listed twice. Each shows its account's avatar, so the account stays visible; local-only repositories show none.
  - A pinned row shows a filled pin, and clicking it unpins the repository.
  - Pinned rows stay visible when groups are folded.
- **Saving.** Pins are saved as repository paths, in order (`SettingsKey.pinnedRepositories`). Removing a repository from the list drops its pin.
- **Naming.**
  - CR-03's per-repository account choice is called "pin" in the code (`pinAccount`, `setPin`, `.pinned`), though never in the UI.
  - It's renamed to "choose" (`chooseAccount`, `setChoice`, `.chosen`), so "pin" has one meaning. Saved choices keep their key.

## Assumption

- "On top of the repo list section" is read as one list at the top of Repositories, shared by all accounts, rather than the top of each account's group.
- That way pinned repositories stay visible when their account's group is folded. Pinning within each group instead would be a small change.

## Steps

1. [x] Rename CR-03's internal "pin" to "choose", with no change in behaviour.
2. [x] `RepositoriesStore`:
   - the pinned paths, with `pin` and `unpin`, saved;
   - `remove` drops the pin.
3. [x] `AppModel`:
   - `repositoryGroups` leaves pinned repositories out of their groups;
   - `pinnedRepositories` lists them, in order.
4. [x] Sidebar:
   - pinned rows first, with the account avatar and a filled pin;
   - the pin button on hover;
   - Pin and Unpin in the context menu, plus an accessibility action.

→ verify:
- Tests:
  - Pins are saved and restored in order.
  - Removing a repository drops its pin.
  - Groups leave out pinned repositories.
- Real run (Computer Use):
  - Hovering shows the pin.
  - Pinning moves the row to the top, and it stays there after a relaunch.
  - Unpinning puts it back in its group.

- Done 2026-12-03:
  - `RepositoriesStore.pinnedPaths`, `pinned`, `setPinned`; `remove` drops the pin.
  - `repositoryGroups` leaves pinned repositories out, and a group left empty goes away.
  - `RepositoryRow` shows the pin on hover, or the account avatar and a filled pin when pinned. The context menu has Pin to Top / Unpin, and the row an accessibility action of the same name.
  - CR-03's internal "pin" is now "choose" (`chooseAccount`, `setChoice`, `.chosen`).
- Real run of the installed Release build (Computer Use):
  - Context menu ▸ Pin to Top moved vn-net-salary-calculator to the top of Repositories, with quangdvn's avatar and a filled pin, and saved it in `pinnedRepositories`. quangdvn's group then held only another-git-ui.
  - The row's Unpin button put it back in its group, in its saved place, and cleared the saved list.
  - The hover itself can't be driven by Computer Use, which doesn't move the pointer. The owner checks it.
- Tests: `keepsPinsInOrderAndDropsThemWithTheirRepository`; the groups test now also checks that a pinned repository leaves its group, and fails without that.

## Done when

The repositories the owner uses most sit at the top of the sidebar, one click away whatever is folded.
