# BF-15: a rare test failure in the accounts' fixed order

Seen on 2026-12-03, twice: `GhAccountTests.decodesEveryHostAndState` failed on the first full test run after a forced rebuild. Status: fixed 2026-12-03 (`fix/account-order`); watched for a recurrence.

## Symptom

- The two github.com accounts came back as octo-two, octo-one instead of octo-one, octo-two (7 failed expectations, the same both times). The other host's account was right.
- It couldn't be reproduced:
  - 60 runs of the GHAuth tests without a rebuild;
  - 4 full runs, each after touching every Swift file;
  - 640,000 concurrent `localizedStandardCompare` calls across 200 fresh processes;
  - 25 freshly built probe binaries.

  None failed.

## Cause

Not proven.
- The input lists octo-one first, and the sort is the only step that can reorder it. So the comparison must have said octo-two < octo-one.
- That comparison is `localizedStandardCompare`, the only locale-aware (ICU) step in the path. Its result also depends on the user's locale, which CR-05's "fixed order" doesn't want.

## Steps

1. [x] Accounts on a host are ordered by login with a non-localized, case-insensitive, numeric comparison (`compare(_:options: [.caseInsensitive, .numeric])`). GitHub logins are ASCII letters, digits and hyphens, so the order users see doesn't change, and ICU and the locale drop out.
2. [ ] If the test fails again after this, it gets a new look with the failing run's details. The cause would then be elsewhere.

→ verify:
- The existing order tests pass, plus numeric order ("octo2" before "octo10") and case ("Octo-one" before "octo-two").

- Done 2026-12-03:
  - `GhAccount.decodeStatus` orders logins with `compare(_:options: [.caseInsensitive, .numeric])`, with no locale. No localized comparison is left in the sources.
  - Step 2 stays open on purpose: it applies only if the test fails again.
- Evidence: `listsEachHostsAccountsInAFixedOrder` checks "Octo-one" before "octo-two", and "octo2", "Octo3", "octo10" in that order. The GHAuth tests pass.

## Done when

The accounts' order doesn't depend on ICU or on the user's locale.
