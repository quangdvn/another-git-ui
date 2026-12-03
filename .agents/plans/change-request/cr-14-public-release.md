# CR-14: a public release on GitHub, version 0.2.0

Asked by the owner on 2026-12-03: "Since I still don't have any plan to public this app via AppStore (We need to have apple developer account right?) … So can we publish the binary … worths a new release away from 0.1.0", and: "basically I don't need to push through Apple Developer account and other people don't need to download from App Store". Status: done 2026-12-03 ([v0.2.0](https://github.com/quangdvn/another-git-ui/releases/tag/v0.2.0)). The first open from a browser download is still the owner's to try.

## Answer

- **The App Store.** Yes, it needs the paid Apple Developer Program. App Review also requires the App Sandbox, and this app can't run sandboxed: it runs gh and git, and gh reads its own settings and Keychain item. So the App Store isn't an option, even with an account.
- **Outside the store.** A downloaded app opens without a warning only when it's signed with a Developer ID and notarized by Apple. Both need the paid program too.
- **A public release without either.** A GitHub Release can carry the app as the Release build makes it today, so nobody has to build it:
  - universal (Apple silicon and Intel), signed ad hoc, with the Hardened Runtime;
  - zipped with `ditto -c -k --keepParent`, which keeps the signature valid;
  - macOS blocks a downloaded copy the first time it's opened, and its user allows it once (below).
- **What it needs to run.** No Xcode. It needs macOS 26 or later, git from the Command Line Tools (`xcode-select --install`), and the GitHub CLI signed in.

## Change

- **Version 0.2.0** (build 2). Since 0.1.0: CR-02 to CR-07, CR-09 to CR-13, BF-01 to BF-17, and the icon (CR-15).
- **The version GitHub sees.** Requests carry the User-Agent "AnotherGitUI/0.1.0", hard-coded. The app passes its bundle's version instead, so it can't go stale again.
- **The release**, after CR-15 and this change are merged:
  - The tag is `v0.2.0` on `main`.
  - The asset is `AnotherGitUI-0.2.0.zip`, the Release build of that tag, made in a clean worktree. Its SHA-256 is in the notes.
  - The notes cover what's new, how to install and open it the first time, how to check the download, and the limits: not notarized, and no automatic updates (each new release is downloaded by hand).
- **First open, in the README and the notes.**
  - Move the app to Applications, then open it. macOS says Apple could not verify it; click Done.
  - In System Settings ▸ Privacy & Security, click Open Anyway, then enter your password.
  - Some macOS 26 builds say the app "is damaged and can't be opened" instead, without Open Anyway. Then run `xattr -dr com.apple.quarantine /Applications/AnotherGitUI.app` in Terminal, and open it again.
- **README.** A Download section before Build and run, and a new status line.
- **AGENTS.md.** The distribution line says releases carry an ad-hoc signed app.
- **Skill `macos-release`.** No longer parked. Its main recipe becomes this release without a paid account; the Developer ID steps stay, for later.
- **Left out.**
  - Automatic updates (Sparkle): macOS would still block each new version the same way, and they need a feed to maintain.
  - A disk image: a zip is enough, since the browser or Finder unzips it.
  - A Homebrew cask: it needs a tap repository. Later, if wanted.

## Steps

1. [x] `project.yml`: version 0.2.0, build 2. The composition root passes "AnotherGitUI/<version>" to `AppModel`, which gives it to each `GitHubClient`.
2. [x] README, AGENTS.md and skill `macos-release`.
   - Evidence, steps 1 and 2:
     - `aPullRequestOnAnotherHostGoesToItsServerWithThatAccountsToken` now checks that every request carries the User-Agent given to `AppModel`. With the hand-off undone, it fails: "Expectation failed … AnotherGitUI/9.9.9".
     - A dry run of the recipe from `main` (`f0f5993`), 2026-12-03:
       - the build was universal (`x86_64 arm64`), `flags=0x10002(adhoc,runtime)` and `TeamIdentifier=not set`, with no entitlements;
       - `codesign --verify --deep --strict` passed, and the zip was 5.8 MB;
       - `spctl` said `rejected`, and `syspolicy_check distribution` reported only "Adhoc Signed App" and "Notary Ticket Missing".
3. [x] After the pull request is merged: tag, build from the tag, zip, install that build, release.
   - Amended while releasing:
     - CR-18 (the walkthrough) and CR-19 (CI) were merged before the tag, so 0.2.0 has them.
     - The app was built from the tagged commit while `main`'s CI ran, and the tag was pushed once CI was green. It's the same commit.
   - Evidence:
     - **The tag.** `v0.2.0` is on `608701c`, `main` after #85, whose CI run was green.
     - **The build.** A clean worktree at that commit, with no `Config/Local.xcconfig`, built with zero warnings:
       - universal (`x86_64 arm64`), `flags=0x10002(adhoc,runtime)`, `TeamIdentifier=not set`, no entitlements;
       - version 0.2.0 (2), with `CFBundleIconName` `AppIcon`;
       - `CDHash` `e37770885f8408c686b22a17342e56c5f4457c36`.
     - **The zip.** `AnotherGitUI-0.2.0.zip`, 7,909,999 bytes, SHA-256 `5b0219af537c3a8e06351ca6bc095141a7948c8205f868ecb5e191f3b6a81a2e`.
     - **A real run of that exact app,** installed in /Applications (Computer Use):
       - it reopened on this repository (CR-16);
       - the sidebar's sections appeared after 3.1 s (BF-18);
       - the commit header showed its author's picture (CR-17);
       - no walkthrough, since version 2 was seen (CR-18);
       - Spotlight lists version 0.2.0.
     - **The release.** A regular release, not a pre-release, and the repository's latest, with the zip attached.
     - **The download, checked.** `gh release download` gave the same SHA-256. The extracted app passes `codesign --verify --deep --strict`, with the same `CDHash` as the installed app. `spctl` says `rejected`, and `syspolicy_check distribution` reports only "Adhoc Signed App" and "Notary Ticket Missing".
     - **Still to come:** the first open of a copy downloaded in a browser, which is quarantined. Open Anyway needs the Mac's password, so it's the owner's to try.

→ verify:
- Tests: GitHub requests carry the User-Agent the app passes. Zero warnings.
- The released build is the one that was run: install the app from the zip, check that About shows 0.2.0 and the icon, and make a real run of the main screens.
- The release, downloaded back with `gh release download`:
  - the checksum matches the notes;
  - `codesign --verify --deep --strict` passes, and the code directory hash equals the installed build's;
  - `spctl` and `syspolicy_check distribution` reject it only because it isn't notarized.
- First open from a download is the owner's to try: Open Anyway needs the Mac's password.

## Done when

Anyone on macOS 26 or later downloads the app from the release page, opens it after one approval, and uses it: no Xcode, no developer account, no App Store.
