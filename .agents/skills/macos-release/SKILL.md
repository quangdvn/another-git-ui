---
name: macos-release
description: Use when publishing a release - version bump, the ad-hoc signed universal app zipped and attached to a public GitHub Release (no paid Apple account), release notes, and checking the published asset. Developer ID, notarization, Sparkle and a Homebrew cask only if the owner joins the Apple Developer Program.
---

# macos-release

Releases are public on GitHub (CR-14, owner decision 2026-12-03): a tag, notes, and the app as a zip. Call them public releases. The owner has no Apple Developer Program membership, so:

- **No App Store.** It needs the program, and App Review requires the App Sandbox, which this app can't use: it runs gh and git, and gh reads its own settings and Keychain item.
- **No Developer ID, no notarization.** The app is signed ad hoc with the Hardened Runtime, like a local Release build. Each downloaded copy is allowed once (README ▸ Download).

## Release without a paid account

1. In a pull request, bump `MARKETING_VERSION` (semver) and `CURRENT_PROJECT_VERSION` (an integer that only ever increases) in `project.yml`. Merge it, and wait for CI to be green on `main`.
2. Tag the merge commit and push the tag: `git tag -a vX.Y.Z -m "Another Git UI X.Y.Z" <commit>`, then `git push origin vX.Y.Z`.
3. `.github/workflows/release.yml` (M6 step 7) runs on the tag, about 6 minutes on `xcode-27`:
   - it builds the universal Release app from the tag, and fails if the tag doesn't match `MARKETING_VERSION` (`vX.Y.Z`, or `vX.Y.Z-rc.N` for a test, which makes a prerelease);
   - it checks `codesign --verify --deep --strict`, `flags=0x10002(adhoc,runtime)` and both architectures;
   - it zips with `ditto` and attaches `AnotherGitUI-X.Y.Z.zip` to a **draft** release whose notes start with the download steps and the SHA-256, then GitHub's generated list of changes.
   - Watch it with `GH_TOKEN=… gh run list --workflow release.yml --limit 1`, then `gh run view <id>`.
4. Check the draft's zip:
   - `gh release download vX.Y.Z -R quangdvn/another-git-ui -p '*.zip' -D <dir>` (without `-R`, `gh` fails with "not a git repository" outside the checkout);
   - its SHA-256 equals the one in the notes;
   - after `ditto -x -k`, `codesign --verify --deep --strict` passes, `codesign -dv` shows `adhoc,runtime` and `TeamIdentifier=not set`, `lipo -archs` prints `x86_64 arm64`, `codesign -d --entitlements -` has no sandbox, and `CFBundleShortVersionString` is X.Y.Z.
5. Install that exact app (skill `xcode-build-test`) and real-run it: the version, the icon, the main screens, and what the release adds.
6. Edit the notes if needed (`gh release edit vX.Y.Z --notes-file <notes>`): what's new first, privacy, known limits (not notarized, no automatic updates). Then publish: `gh release edit vX.Y.Z --draft=false --latest`.
7. Check the published asset again: download it, and its SHA-256 and `CDHash` (`codesign -dvvv`) equal the tested app's.
8. Remove the download folders.

Without the workflow (it's down, or for a local check), build from the tag in a clean worktree, so no local file such as `Config/Local.xcconfig` gets in, then zip and check the same way:

```sh
git worktree add --detach "$TMPDIR/agui-vX.Y.Z" vX.Y.Z && cd "$TMPDIR/agui-vX.Y.Z"
xcodegen generate
xcodebuild -project AnotherGitUI.xcodeproj -scheme AnotherGitUI -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath .build/xcode DSTROOT="$TMPDIR/agui-vX.Y.Z.dst" install
```

Verified 2026-12-03 with a throwaway `v0.2.0-rc.1`: the draft's 8.1 MB zip passed every check, then the draft and the tag were deleted (`gh release delete <tag> --yes --cleanup-tag`).

## Gatekeeper, for an ad-hoc app (checked 2026-12-03, macOS 27.2)

- `spctl -a -vvv -t exec` prints `rejected`.
- `syspolicy_check distribution` reports exactly two issues: "Adhoc Signed App" (a warning) and "Notary Ticket Missing" (fatal).
- A downloaded copy gets "Apple could not verify…", then System Settings ▸ Privacy & Security ▸ Open Anyway, which asks for the user's password.
- Some macOS 26.5 builds say "is damaged" instead, with no Open Anyway. `xattr -dr com.apple.quarantine <app>` fixes that.
- An agent never clicks Open Anyway or types a password: hand that to the owner.

## If the owner joins the Apple Developer Program (not now)

- **Prerequisites,** which the owner handles; agents never touch the secrets:
  - a "Developer ID Application" certificate in the login keychain (`security find-identity -v -p codesigning`);
  - notary credentials stored with `xcrun notarytool store-credentials AGUI_NOTARY --apple-id <id> --team-id <TEAMID> --password <app-specific-password>`;
  - for Sparkle, an EdDSA key pair made with its `generate_keys`. Only `SUPublicEDKey` goes in Info.plist.
- **Archive and export:**
  - `xcodebuild … -configuration Release -archivePath .build/AnotherGitUI.xcarchive archive`;
  - then `-exportArchive`, with an `ExportOptions.plist` whose `method` is `developer-id`, plus the `teamID`.
- **Notarize:**
  - `xcrun notarytool submit <zip> --keychain-profile AGUI_NOTARY --wait`; on failure, `xcrun notarytool log <id> --keychain-profile AGUI_NOTARY`;
  - then `xcrun stapler staple <app>`, and zip again;
  - `spctl -a -vvv -t exec` must then report `source=Notarized Developer ID`.
- **Sparkle and Homebrew:**
  - run `sign_update <zip>`, and add an `<item>` to `appcast.xml`;
  - update the `another-git-ui.rb` cask in a tap with `version`, `sha256` and the asset `url`, plus `depends_on macos: ">= :tahoe"`, `depends_on formula: "gh"`, and `zap trash:` for `~/Library/Application Support/AnotherGitUI`.

## Never

- Commit certificates, passwords, notary keys or the Sparkle private key.
- Ship with App Sandbox enabled. gh would then fail to read its own config and Keychain item.
