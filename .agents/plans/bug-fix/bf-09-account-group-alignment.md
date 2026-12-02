# BF-09: account groups don't line up with Other GitHub and Local only

Reported by the owner on 2026-12-03, with a screenshot of the sidebar: "align the spacing just like Other Github and Local only section for all the accounts". Status: fixed 2026-12-03 (`fix/account-group-alignment`).

## Cause

- Other GitHub, Local only and Add Repository… are `Label`s. The sidebar gives a label's icon a fixed slot, so their titles start at the same place.
- An account group's label is an `HStack` of a 16 pt avatar and the login, spaced 6 pt (CR-03). So its avatar sits further left and its login starts about 8 pt before the other titles.

## Steps

1. [x] The account group's label is a `Label`, with the login as its title and the avatar (or monogram) as its icon. It gets the same icon slot and title position as the others.

→ verify:
- A real run (Computer Use): every group title starts at the same x, accounts and Other GitHub and Local only alike, light and dark.

- Evidence: a real run of the installed build (Computer Use), 2026-12-03.
  - Dark: the titles of the three account groups and Other GitHub start at x = 347 in the accessibility tree, and Local only at 346.
  - Light: a screenshot shows the titles in one column, with each account's avatar in the same icon slot as the other groups' icons.

## Done when

The sidebar's group titles form one straight column.
