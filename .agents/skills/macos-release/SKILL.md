---
name: macos-release
description: Parked - the app ships as source only (owner decision 2026-12-01). Use only if the owner asks to publish binaries - version bumps, Developer ID signing with Hardened Runtime, notarization and stapling, Sparkle 2 updates, GitHub Release assets and the Homebrew cask.
---

# macos-release

> **Parked.** The owner builds and runs the app locally, and others build it from source (plan `.agents/plans/roll-out-1/06-m5-oss-readiness.md`). Don't add Sparkle, signing identities or notarization unless the owner asks to publish binaries.

## Source-only releases (how v0.1.0 was made, 2026-12-02)

1. Check that `MARKETING_VERSION` in `project.yml` matches the version, and wait for CI to be green on that `main` commit.
2. `git tag -a vX.Y.Z -m "Another Git UI X.Y.Z" <commit>`, then `git push origin vX.Y.Z` (SSH alias `me-github`; the repository's own identity).
3. `GH_TOKEN="$(gh auth token -h github.com -u quangdvn)" gh release create vX.Y.Z --verify-tag --title "Another Git UI X.Y.Z" --notes-file <notes>`, with no assets. Write the notes in Markdown, with what's in the release, privacy, and known limits.

## Prerequisites (the user owns these; agents never handle the secrets)

- Apple Developer Program membership and a "Developer ID Application" certificate in the login keychain. Check with `security find-identity -v -p codesigning`.
- Notary credentials, stored once by the user: `xcrun notarytool store-credentials AGUI_NOTARY --apple-id <id> --team-id <TEAMID> --password <app-specific-password>`.
- A Sparkle EdDSA key pair, generated once by the user with Sparkle's `generate_keys`. The private key stays in the keychain; only `SUPublicEDKey` goes into Info.plist.

## Release steps

1. Bump `MARKETING_VERSION` (semver) and `CURRENT_PROJECT_VERSION` (an integer that only ever increases) in `project.yml`, then run `xcodegen generate`.
2. Archive: `xcodebuild -project AnotherGitUI.xcodeproj -scheme AnotherGitUI -configuration Release -archivePath .build/AnotherGitUI.xcarchive archive`.
3. Export: `xcodebuild -exportArchive -archivePath .build/AnotherGitUI.xcarchive -exportOptionsPlist ExportOptions.plist -exportPath .build/export`. In `ExportOptions.plist`, set `method` to `developer-id` and set `teamID`.
4. Verify the signature:
   - `codesign --verify --deep --strict --verbose=2 .build/export/AnotherGitUI.app`
   - `codesign -d --entitlements - …` shows no app-sandbox entitlement
   - `codesign -dv …` shows `flags=0x10000(runtime)`
5. Notarize:
   - `ditto -c -k --keepParent .build/export/AnotherGitUI.app .build/AnotherGitUI.zip`
   - `xcrun notarytool submit .build/AnotherGitUI.zip --keychain-profile AGUI_NOTARY --wait`
   - If it fails: `xcrun notarytool log <submission-id> --keychain-profile AGUI_NOTARY`
6. Staple and check:
   - `xcrun stapler staple .build/export/AnotherGitUI.app`, then zip it again.
   - `spctl -a -vvv -t exec .build/export/AnotherGitUI.app` must report `source=Notarized Developer ID`.
7. Sparkle: run `sign_update .build/AnotherGitUI.zip`, then add an `<item>` to `appcast.xml` with the version, length and EdDSA signature. The app reads the appcast from `SUFeedURL`.
8. GitHub Release: `GH_TOKEN="$(gh auth token -h github.com -u quangdvn)" gh release create vX.Y.Z .build/AnotherGitUI.zip --title vX.Y.Z --notes-file <notes>`.
9. Homebrew: in the `quangdvn/homebrew-tap` repo, update `Casks/another-git-ui.rb`:
   - `version`, `sha256` (from `shasum -a 256`) and a `url` pointing at the release asset
   - `depends_on macos: ">= :tahoe"` and `depends_on formula: "gh"`
   - `zap trash:` for `~/Library/Application Support/AnotherGitUI`

## Never

- Commit certificates, passwords, notary keys or the Sparkle private key.
- Ship with App Sandbox enabled. gh would then fail to read its own config and Keychain item.
