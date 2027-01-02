# Releasing Winch

This guide is for maintainers. GitHub builds the Apple Silicon executables.
A maintainer signs those binaries on a Mac, submits the signed DMG to Apple,
then uploads the verified assets to an existing GitHub draft. Publishing is a separate manual step.

## Versioning

[VERSION](../VERSION) contains the next release number in `X.Y.Z` form, without the `v` prefix. Winch.app and all three command-line tools share that version. Use `-version` to check any tool.

SwiftPM embeds the version at build time. Development builds include `-dev` and the short Git revision when available, for example `0.1.0-dev+abc1234`. Packaging builds with `WINCH_RELEASE` so local rehearsals and release archives both report the plain version.

## Rehearse locally

Run `make test-release` on macOS 26 with Xcode 26 and Swift 6.2 or later.
It builds the arm64 tools, exercises the piped installer in a temporary home
and simulates the signing handoff. The tests use ad-hoc signatures and stand-ins
for GitHub and Apple. They need no release credentials, tags or uploads.

`make release` just builds the rehearsal files in `build/release/`. The default
installer label is `vX.Y.Z-local`, derived from `VERSION`. This creates no Git tag. Those files are for testing only. The generated installer
expects a public, versioned download URL.

## Preview the disk image

Run `make dmg-tools` once per checkout to install the pinned disk image tools in
`build/dmg-env`. Then run `make dmg-preview` and open `build/Winch-preview.dmg`.
This preview uses the local ad-hoc app and does not contact Apple or GitHub.
Check the icons, labels and drag target at normal and Retina resolutions.

`scripts/DiskImage.swift` draws the background using `scripts/dmg-landscape.png`.
`scripts/build-dmg.py` positions the icons without scripting Finder. Leave
the app’s extension visibility to Finder. Setting it on the app adds metadata
that breaks strict code signature verification.

## Set up the signing Mac once

Run `make dmg-tools` before signing if you skipped the preview.

1. Install a recent GitHub CLI with `gh attestation verify` support. Run
   `gh auth status` and confirm your account can read Actions artifacts and
   attestations and upload release assets to CubicalMarks/winch.
2. Install a **Developer ID Application** certificate and its private key in
   your login Keychain. Use a team authorized to distribute Winch. Find the
   full identity and save it in this checkout's local Git configuration.
   Replace the example with the exact quoted name, including the team ID.

   ```sh
   security find-identity -v -p codesigning
   git config --local winch.signingIdentity 'Developer ID Application: Example Company (TEAMID1234)'
   ```

3. Create an [app-specific password](https://support.apple.com/en-us/102654)
   for the Apple Account on that team. Run the following in a private Terminal
   window, substituting your Apple Account email and the same team ID.
   Enter the app-specific password at the secure prompt. The command validates
   the credentials with Apple and saves them in the local Keychain.

   ```sh
   xcrun notarytool store-credentials winch-notary --apple-id 'you@example.com' --team-id TEAMID1234
   xcrun notarytool history --keychain-profile winch-notary >/dev/null
   ```

Keep the certificate's private key and Apple credentials off GitHub. Repeat
the Git configuration step for a new clone. The Keychain profile is per user.

## CI and branch protection

Use pull requests for all changes to `main`. The **Protect main** ruleset
requires an up-to-date branch and both GitHub Actions checks,
`check-changes` and `test-and-build`. Merging does not start another CI run.

Only a PR changing exactly `VERSION` and `CHANGELOG.md` skips the Mac job.
`check-changes` validates the version format and checks that `## Unreleased`
is followed by a matching dated release heading. The skipped `test-and-build`
job satisfies its required check. All other PRs run the full macOS suite. A version tag
always runs the full release workflow, including packaging and attestation.

## Prepare a version

1. Set `VERSION` to the intended release number. Move the Unreleased entries in
   [CHANGELOG.md](../CHANGELOG.md) under a dated version heading and leave a new
   Unreleased section at the top. Use `## X.Y.Z - YYYY-MM-DD` for the release.
   Open a PR with those two files. After checks pass, merge it and fast-forward
   your local `main`. Review the release commit, including the workflow, installer
   template and signing scripts. Run `make test-release` from the clean checkout.
2. **When ready to create a draft**, use an unused tag matching `VERSION`. Packaging and local signing reject a mismatch. These commands
   create a tag and trigger the [release workflow](../.github/workflows/release.yml).

   ```sh
   git tag v0.1.0
   git push origin refs/tags/v0.1.0
   ```

3. Wait for **Prepare release** to succeed. Its macOS job checks lint, docs,
   tests and packaging, generates a GitHub build provenance attestation for
   the ad-hoc signed ZIP and saves it in the Actions artifact `winch-release`.
   A separate job creates an empty draft. Leave the draft unpublished.
4. From the clean, reviewed checkout at the tagged commit, run the following
   with the same version. This contacts Apple and uploads assets to GitHub.

   ```sh
   make sign-release RELEASE_TAG=v0.1.0
   ```

5. Check the draft, release notes and all four assets before manually
   publishing on GitHub. Download the assets together into a fresh directory
   and run `shasum -a 256 -c SHA256SUMS`. Test the installer from a clean Mac
   after publication. The versioned URL is unavailable to anonymous users
   while the release is a draft.

## What the signing command verifies

[The local script](../scripts/sign_release.py) checks the remote tag against
HEAD and requires an empty draft. It downloads the successful tag build and
uses [GitHub attestations](https://cli.github.com/manual/gh_attestation_verify)
to check the repository, workflow, tag, commit and GitHub-hosted runner.
Provenance identifies the build. Maintainers still need to review the code.

The ZIP contains one app, `Winch.app`. The signing script checks the exact file list and verifies the app and nested code before repackaging the arm64 binaries without recompiling or executing them. It signs all three tools and then seals the app with `WinchLauncher` as its main executable. The launcher opens the bundled `Setup.command` in Terminal. The curl installer verifies the ZIP checksum, signing team and identifiers, then calls the same script directly. The LaunchAgent starts `winch-hotkey` directly at login.

The local script creates a compressed disk image from that ZIP with a link to Applications, signs it and submits it to Apple. Only an accepted image with a validated stapled ticket can proceed. It regenerates `SHA256SUMS` after stapling, then uploads the DMG, ZIP, checksums and `install.sh`. The ZIP contains the identical signed app and may require network access to retrieve its ticket. The GitHub attestation covers the input ZIP. [Apple’s notarization guide](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).

For a clean VM check, download the DMG in Safari. Open the app on the mounted image to verify the move reminder. Drag it into Applications, eject the image and open the installed copy. Decline CLI links and accept shortcuts. Verify the permission prompts, Command–Tab thumbnails, the login item name and shortcuts after logging in again. Reopen Winch to exercise management and uninstall. Use a fresh snapshot for the curl installer.

## If something fails

- **Missing identity or profile** — repeat the relevant setup step. Check that
  the signing identity includes its private key and the team IDs agree.
- **Tag or provenance mismatch** — stop and review the remote tag, commit,
  workflow and Actions run. Never substitute a different build. If the artifact
  expired, rerun the packaging job for the reviewed tag and check the draft.
- **Apple rejected the submission** — use the printed submission ID to inspect
  the log. If interrupted, use `notarytool history` to check the submission.
  Local staging files are temporary. A retry signs and submits again.

  ```sh
  xcrun notarytool log SUBMISSION_ID --keychain-profile winch-notary
  ```

- **Partial upload** — inspect the draft. The command refuses to overwrite
  assets. Remove only confirmed incomplete draft assets before retrying.
  Never combine a ZIP and installer from different signing runs.
