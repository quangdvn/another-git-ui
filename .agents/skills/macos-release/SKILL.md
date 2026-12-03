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
2. Tag the merge commit: `git tag -a vX.Y.Z -m "Another Git UI X.Y.Z" <commit>`, then `git push origin vX.Y.Z`.
3. Build from the tag in a clean worktree, so no local file (`Config/Local.xcconfig`, a team) gets in. The commit can also be built while `main`'s CI runs, and tagged once it's green (v0.2.0 was):

   ```sh
   git worktree add --detach "$TMPDIR/agui-vX.Y.Z" vX.Y.Z && cd "$TMPDIR/agui-vX.Y.Z"
   xcodegen generate
   xcodebuild -project AnotherGitUI.xcodeproj -scheme AnotherGitUI -configuration Release \
     -destination 'generic/platform=macOS' -derivedDataPath .build/xcode DSTROOT="$TMPDIR/agui-vX.Y.Z.dst" install
   ```

4. Check the app:
   - `codesign --verify --deep --strict --verbose=2` passes;
   - `codesign -dv` shows `flags=0x10002(adhoc,runtime)` and `TeamIdentifier=not set`;
   - `lipo -archs …/Contents/MacOS/AnotherGitUI` prints `x86_64 arm64`;
   - `codesign -d --entitlements -` is empty (no sandbox);
   - `CFBundleShortVersionString` is X.Y.Z.
5. Zip it, keeping the signature: `ditto -c -k --keepParent <app> AnotherGitUI-X.Y.Z.zip`, then `shasum -a 256` the zip. v0.2.0's was 7.9 MB.
6. Install that exact app (skill `xcode-build-test`) and real-run it: the version in Finder's Get Info, the icon, the main screens.
7. Publish: `GH_TOKEN="$(gh auth token -h github.com -u quangdvn)" gh release create vX.Y.Z AnotherGitUI-X.Y.Z.zip --verify-tag --title "Another Git UI X.Y.Z" --notes-file <notes>`. The notes cover:
   - what's new;
   - download and first open, as in the README;
   - the SHA-256;
   - privacy;
   - known limits: not notarized, no automatic updates.
8. Check the published asset:
   - `gh release download vX.Y.Z -p '*.zip' -D <dir>`;
   - the SHA-256 matches;
   - after `ditto -x -k`, `codesign --verify --deep --strict` passes, and the `CDHash` (`codesign -dvvv`) equals the tested app's.
9. Remove the worktree and the build folders.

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
