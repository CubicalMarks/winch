"""Sign a verified Winch Actions build locally and fill its empty draft."""

import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import zipfile

REPO = "CubicalMarks/winch"
ARCHIVE = "winch-macos-arm64.zip"
PRODUCTS = ("winch", "winch-switch", "winch-hotkey")
PROFILE = "winch-notary"


def output(*args):
    return subprocess.check_output(args, text=True).strip()


def run(*args):
    subprocess.run(args, check=True)


def check_draft(tag, sha):
    ref = "refs/tags/" + tag
    refs = output("git", "ls-remote", "https://github.com/" + REPO + ".git",
                  ref, ref + "^{}")
    commits = {name: commit for commit, name in (line.split() for line in refs.splitlines())}
    if commits.get(ref + "^{}", commits.get(ref)) != sha:
        raise ValueError("Check out the reviewed commit matching the GitHub tag.")
    draft = json.loads(output("gh", "release", "view", tag, "--repo", REPO,
                              "--json", "databaseId,isDraft,tagName,assets"))
    if not draft["isDraft"] or draft["tagName"] != tag or draft["assets"]:
        raise ValueError("Expected an empty draft for this tag. No assets will be replaced.")
    return draft["databaseId"]


def download(tag, sha, stage):
    runs = json.loads(output("gh", "run", "list", "--repo", REPO, "--workflow", "release.yml",
                             "--commit", sha, "--event", "push", "--status", "success",
                             "--json", "headBranch,databaseId"))
    match = next((r for r in runs if r["headBranch"] == tag), None)
    if not match:
        raise ValueError("No successful release workflow found for this tag and commit.")
    run("gh", "run", "download", str(match["databaseId"]), "--repo", REPO,
        "--name", "winch-release", "--dir", stage / "download")
    archive = stage / "download" / ARCHIVE
    run("gh", "attestation", "verify", archive, "--repo", REPO,
        "--signer-workflow", REPO + "/.github/workflows/release.yml",
        "--source-ref", "refs/tags/" + tag, "--source-digest", sha,
        "--deny-self-hosted-runners")

    # Read only fixed filenames. Never run programs or scripts from the artifact.
    binaries = stage / "bin"
    binaries.mkdir()
    with zipfile.ZipFile(archive) as source:
        if sorted(source.namelist()) != sorted(PRODUCTS):
            raise ValueError("Unexpected release archive contents.")
        for name in PRODUCTS:
            binary = binaries / name
            binary.write_bytes(source.read(name))
            run("codesign", "--verify", "--strict", binary)
    return binaries


def sign_release(tag, stage):
    if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag):
        raise ValueError("Specify a version tag with RELEASE_TAG=vX.Y.Z.")
    if output("git", "status", "--porcelain"):
        raise ValueError("Use a clean checkout of the reviewed release commit.")
    identity = output("git", "config", "--local", "--default", "", "--get", "winch.signingIdentity")
    match = re.fullmatch(r"Developer ID Application: .+ \(([A-Z0-9]{10})\)", identity)
    if not match:
        raise ValueError("Set winch.signingIdentity to the full Developer ID Application name.")
    sha = output("git", "rev-parse", "HEAD")
    draft_id = check_draft(tag, sha)
    binaries = download(tag, sha, stage)
    signed = stage / "signed"
    print(f"Signing {tag} ({sha}) with {identity}", flush=True)
    run("/bin/sh", "scripts/package-release.sh", binaries, signed, identity, match[1])

    result = json.loads(output("xcrun", "notarytool", "submit", signed / ARCHIVE,
                               "--keychain-profile", PROFILE, "--wait", "--output-format", "json"))
    print(f"Notarization {result['id']}: {result['status']}")
    if result["status"] != "Accepted":
        raise ValueError("Apple did not accept the archive. Check the notarytool log.")
    if check_draft(tag, sha) != draft_id:
        raise ValueError("Draft changed during notarization. Upload cancelled.")
    run("gh", "release", "upload", tag, "--repo", REPO, signed / ARCHIVE,
        signed / "SHA256SUMS", signed / "install.sh")
    print("Signed assets uploaded. The release is still a draft.")


if __name__ == "__main__":
    try:
        with tempfile.TemporaryDirectory() as directory:
            sign_release(os.environ.get("RELEASE_TAG", ""), Path(directory))
    except subprocess.CalledProcessError as error:
        if error.stdout:
            print(error.stdout, file=sys.stderr)
        sys.exit(str(error))
    except (ValueError, OSError, zipfile.BadZipFile) as error:
        sys.exit(str(error))
