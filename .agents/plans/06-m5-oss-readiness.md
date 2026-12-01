# M5: OSS readiness

Goal: anyone can clone, build and run the app from source in a few minutes. No binaries are published.
- Owner decision (2026-12-01): no Developer ID, notarization, Sparkle or Homebrew cask for now. Skill `macos-release` keeps those steps parked.
- Branch: `m5-oss-readiness`. Skill: `xcode-build-test`.

## Steps

1. [ ] README:
   - What the app does, with light and dark screenshots taken from the snapshot PNGs.
   - Requirements: macOS 26+, Xcode 27.2+, XcodeGen, and `gh` signed in.
   - Build and run commands.
   - How the gh login is used: tokens are read from gh and kept in memory only.
   - Troubleshooting, e.g. gh not found when the app is launched from Finder → set its path in Settings.
2. [ ] Local install: document a Release build (`xcodebuild -configuration Release … build`, ad-hoc signed) and copying the `.app` to `/Applications`. Note that a locally built app carries no quarantine flag, so Gatekeeper doesn't block it.
3. [ ] Contributing section in the README: branch + PR, Conventional Commits, `swift test` before every PR. The MIT `LICENSE` has been in the repo since 2026-12-01.
4. [ ] CI: a GitHub Actions workflow on a macOS runner that runs `xcodegen generate`, `swift test` and `xcodebuild build`. First check that a hosted runner image has Xcode 27.2; if none does, skip this step and note why.
5. [ ] Tag `v0.1.0` and create a GitHub Release (notes only, no binaries) as quangdvn.

## Done when

- A fresh clone builds and runs using only the README commands.
- CI is green on `main`, or the README states why there is no CI yet.
