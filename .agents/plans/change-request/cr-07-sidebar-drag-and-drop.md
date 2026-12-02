# CR-07: drag repositories to reorder them or move them to another account

Requested by the owner on 2026-12-02: "Perhaps we can introduce drag and drop (MacOS/iOS style) to sort the repo within one section or between sections on the left menu". Status: open. Builds on CR-05 and CR-06.

## Change

- **Dragging.** Repository rows can be dragged, with the system's insertion line, as in Finder's or Mail's sidebar. Where a row is dropped decides what happens:
  - within its group, or within the pinned list: the list is reordered;
  - onto the pinned list: the repository is pinned at that place;
  - from the pinned list into a group: it's unpinned;
  - into another account's group: it uses that account from now on, the same as Account ▸ <login>, and lands where it was dropped.
- **Refused drops.**
  - Other GitHub and Local only accept reordering only. Dropping there wouldn't say which account to use.
  - A local-only repository can't move into an account's group, because it has no GitHub remote. Refused drops show no insertion line.
- **Saving.** The order is saved: the linked repositories' saved order, and the pinned order.
- **Unchanged.** Dropping a folder from Finder onto the sidebar still adds a repository.

## Steps

1. [ ] `RepositoriesStore`: move a repository before another one, and reorder the pinned list, both saved.
2. [ ] `AppModel`: move a repository to a group at an index. This reorders, pins or unpins, and chooses the account as needed, and refuses the drops above.
3. [ ] Sidebar:
   - rows are draggable with an app-internal type (`Transferable`);
   - each group's rows and the pinned rows accept drops at an index.

→ verify:
- Tests: each kind of move, and each refused drop.
- Real run (Computer Use drags):
  - reorder within a group;
  - move a repository to another account, after which the header chip says "You chose …";
  - pin by dragging up;
  - the order survives a relaunch;
  - a Finder folder drop still adds a repository.

## Done when

Repositories can be arranged by dragging, and the group a repository sits in always matches the account it uses.
