# Releasing Winch

This guide is for maintainers. GitHub builds the Apple Silicon executables.
A maintainer signs those binaries on a Mac, submits the signed ZIP to Apple,
then uploads it to an existing GitHub draft. Publishing is a separate manual step.

## Rehearse locally

Run `make test-release` on macOS 26 with Xcode 26 and Swift 6.2 or later.
It builds the arm64 tools, exercises the piped installer in a temporary home
and simulates the signing handoff. The tests use ad-hoc signatures and stand-ins
for GitHub and Apple. They need no release credentials, tags or uploads.

`make release` just builds the rehearsal files in `build/release/`. The default
tag is `v0.0.0-local`. Those files are for testing only. The generated installer
expects a public, versioned download URL.

## Set up the signing Mac once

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

## Prepare a version

1. Review the release commit, including the workflow, installer template and
   signing scripts. Start from a clean checkout with that commit already on
   GitHub. Run `make test-release`.
2. **When ready to create a draft**, choose an unused version. These commands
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

5. Check the draft, release notes and all three assets before manually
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

Only `winch`, `winch-switch` and `winch-hotkey` are accepted. The script
verifies the input signatures and repackages the arm64 binaries without
recompiling or executing them. Each gets its existing identifier, hardened
runtime, secure timestamp and a Developer ID signature. The installer checks
the signing team and executable identifiers as well as the ZIP digest.

Apple receives the signed `winch-macos-arm64.zip`. Only an `Accepted` response
allows the upload of that exact ZIP, its `SHA256SUMS` and the regenerated
`install.sh`. The GitHub attestation covers the input ZIP, whose bytes change
during signing. Apple [doesn't support stapling tickets to standalone binaries
or ZIPs](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).
Gatekeeper may need network access to retrieve the ticket.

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
