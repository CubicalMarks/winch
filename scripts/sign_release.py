"""Sign a verified Winch Actions build locally and fill its empty draft."""

import hashlib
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
DMG = "winch-macos-arm64.dmg"
PRODUCTS = ("winch", "winch-switch", "winch-hotkey", "WinchLauncher")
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

    # Extract only the expected files as regular files, never artifact-supplied links.
    contents = stage / "Winch.app/Contents"
    files = ["Info.plist", "Resources/Winch.icns", "_CodeSignature/CodeResources"]
    files.extend("Resources/" + name for name in ("Setup.command", "install-agent.sh", "update.sh", "install-app.sh", "hotkeys.conf", "winch.1", "_winch",
                                                   "io.github.cubicalmarks.winch-hotkey.plist"))
    files.extend("MacOS/" + name for name in PRODUCTS)
    with zipfile.ZipFile(archive) as source:
        expected = ["Winch.app/Contents/" + name for name in files]
        if sorted(info.filename for info in source.infolist() if not info.is_dir()) != sorted(expected):
            raise ValueError("Unexpected release archive contents.")
        for path in files:
            target = contents / path
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(source.read("Winch.app/Contents/" + path))
            if path.startswith("MacOS/") or path.endswith(".command"):
                target.chmod(0o755)
    run("codesign", "--verify", "--deep", "--strict", contents.parent)
    return contents / "MacOS"


def notarize(signed, identity):
    # Both downloads carry the same sealed app. Only the disk image is stapled.
    image = signed / DMG
    run("build/dmg-env/bin/python", "scripts/build-dmg.py", signed / ARCHIVE, image)
    run("codesign", "--sign", identity, "--timestamp", image)
    run("codesign", "--verify", "--strict", image)
    result = json.loads(output("xcrun", "notarytool", "submit", image,
                               "--keychain-profile", PROFILE, "--wait", "--output-format", "json"))
    print(f"Notarization {result['id']}: {result['status']}", flush=True)
    if result["status"] != "Accepted":
        raise ValueError("Apple did not accept the disk image. Check the notarytool log.")
    run("xcrun", "stapler", "staple", image)
    run("xcrun", "stapler", "validate", image)
    (signed / "SHA256SUMS").write_text("".join(
        f"{hashlib.sha256((signed / name).read_bytes()).hexdigest()}  {name}\n"
        for name in (ARCHIVE, DMG)))


def sign_release(tag, stage):
    if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag):
        raise ValueError("Specify a version tag with RELEASE_TAG=vX.Y.Z.")
    if tag != "v" + Path("VERSION").read_text().strip():
        raise ValueError("RELEASE_TAG must match VERSION.")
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

    notarize(signed, identity)
    if check_draft(tag, sha) != draft_id:
        raise ValueError("Draft changed during notarization. Upload cancelled.")
    run("gh", "release", "upload", tag, "--repo", REPO, signed / DMG, signed / ARCHIVE,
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
