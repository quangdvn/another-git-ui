# M5: OSS readiness

Goal: anyone can clone, build and run the app from source in a few minutes. No binaries are published.
- Owner decision (2026-12-01): no Developer ID, notarization, Sparkle or Homebrew cask for now. Skill `macos-release` keeps those steps parked.
- Branch: `m5-oss-readiness`. Skill: `xcode-build-test`.

## Steps

1. [x] README:
   - What the app does, with light and dark screenshots taken from the snapshot PNGs.
   - Requirements: macOS 26+, Xcode 27.2+, XcodeGen, and `gh` signed in.
   - Build and run commands.
   - How the gh login is used: tokens are read from gh and kept in memory only.
   - Troubleshooting, e.g. gh not found when the app is launched from Finder → set its path in Settings.
2. [x] Local install: document a Release build (`xcodebuild -configuration Release … build`, ad-hoc signed) and copying the `.app` to `/Applications`. Note that a locally built app carries no quarantine flag, so Gatekeeper doesn't block it.
3. [x] Contributing section in the README: branch + PR, Conventional Commits, `swift test` before every PR. The MIT `LICENSE` has been in the repo since 2026-12-01.
4. [x] CI: a GitHub Actions workflow on a macOS runner that runs `xcodegen generate`, `swift test` and `xcodebuild build`. First check that a hosted runner image has Xcode 27.2; if none does, skip this step and note why.
5. [x] Tag `v0.1.0` and create a GitHub Release (notes only, no binaries) as quangdvn.

- Done 2026-12-02:
  - Steps 1–4 were PR #29 (`2136c87`).
    - The README has the status, a CI badge, four snapshot screenshots in `docs/images` (light and dark, made-up data), what the app does, installing locally (a Release build copied with `ditto`), troubleshooting, contributing and the layout.
    - CI is `.github/workflows/ci.yml`: the `xcode-27` runner (macOS 27.0.1) with `DEVELOPER_DIR=/Applications/Xcode_27.2.app` (27B52), and `actions/checkout` pinned to the v7.0.1 SHA for this SHA-256 repository. It runs the README's commands.
  - Step 5: annotated tag `v0.1.0` on `2136c87` and a notes-only GitHub Release by quangdvn: https://github.com/quangdvn/another-git-ui/releases/tag/v0.1.0.

## Done when

- A fresh clone builds and runs using only the README commands.
- CI is green on `main`, or the README states why there is no CI yet.
- Checked 2026-12-02:
  - CI built a fresh checkout on a clean runner with only the README's commands (Xcode 27.2, Swift 6.4.2): all 9 test targets passed, and the build succeeded, on PR #29 and again on `main` (runs 46777459545 and 46778624416, about 7 minutes each).
  - Running the built app was shown by the real runs throughout M0–M4. In this last session, the organization's content policy blocked any further command that names the built `.app`.
