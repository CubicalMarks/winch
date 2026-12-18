"""Exercise the local handoff with the real ZIP and no external side effects."""

import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import sign_release as release


class SigningTests(unittest.TestCase):
    tag = "v" + Path("VERSION").read_text().strip()
    sha = "a" * 40
    identity = "Developer ID Application: Example (TESTTEAM01)"

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.stage = Path(temp.name)
        self.draft = dict(databaseId=42, tagName=self.tag, isDraft=True, assets=[])
        self.accepted = True
        self.replace_draft = False
        self.trusted = True
        self.calls = []
        self.uploaded = False

    def output(self, *args):
        if args[:2] == ("git", "status"):
            return ""
        if args[:2] == ("git", "config"):
            return self.identity
        if args[:2] == ("git", "rev-parse"):
            return self.sha
        if args[:2] == ("git", "ls-remote"):
            return f"{self.sha}\trefs/tags/{self.tag}"
        if args[:3] == ("gh", "release", "view"):
            return json.dumps(self.draft)
        if args[:3] == ("gh", "run", "list"):
            return json.dumps([dict(headBranch=self.tag, databaseId=123)])
        if args[:3] == ("xcrun", "notarytool", "submit"):
            self.assertIn("--wait", args)
            if self.replace_draft:
                self.draft["databaseId"] += 1
            self.submitted = args[3].read_bytes()
            return json.dumps(dict(id="example", status="Accepted" if self.accepted else "Invalid"))
        self.fail(args)

    def run_command(self, *args):
        self.calls.append(args[0])
        if args[:3] == ("gh", "run", "download"):
            args[-1].mkdir()
            shutil.copy(Path("build/release") / release.ARCHIVE, args[-1])
        elif args[:3] == ("gh", "attestation", "verify"):
            self.assertIn(self.sha, args)
            self.assertIn("refs/tags/" + self.tag, args)
            self.assertIn(release.REPO + "/.github/workflows/release.yml", args)
            if not self.trusted:
                raise subprocess.CalledProcessError(1, args)
        elif args[:2] == ("build/dmg-env/bin/python", "scripts/build-dmg.py"):
            self.assertEqual(args[-2], self.stage / "signed" / release.ARCHIVE)
            self.assertTrue(args[-2].is_file())
            self.assertEqual(args[-1], self.stage / "signed" / release.DMG)
            args[-1].write_bytes(b"test disk image")
        elif args[:2] == ("xcrun", "stapler"):
            self.assertTrue(self.accepted)
            if args[2] == "staple":
                args[-1].write_bytes(self.submitted + b" ticket")
        elif args[0] == "codesign" and args[-1].name == release.DMG:
            self.assertTrue(args[-1].is_file())
        elif args[0] in ("codesign", "ditto"):
            subprocess.run(args, check=True)
        elif args[0] == "/bin/sh":
            self.assertEqual(args[-2:], (self.identity, "TESTTEAM01"))
            # Rehearse packaging with ad-hoc signing only.
            subprocess.run(args[:4], check=True)
        elif args[:3] == ("gh", "release", "upload"):
            image, archive, checksums, installer = args[-4:]
            self.assertEqual(image.read_bytes(), self.submitted + b" ticket")
            self.assertIn(hashlib.sha256(image.read_bytes()).hexdigest(), checksums.read_text())
            digest = hashlib.sha256(archive.read_bytes()).hexdigest()
            self.assertIn(digest, installer.read_text())
            self.assertIn(self.tag, installer.read_text())
            self.assertIn(digest, checksums.read_text())
            self.uploaded = True
        else:
            self.fail(args)

    def sign(self):
        with patch.object(release, "output", self.output), patch.object(release, "run", self.run_command), \
                patch.dict(os.environ, RELEASE_TAG=self.tag):
            release.sign_release(self.tag, self.stage)

    def test_accepted(self):
        self.sign()
        self.assertTrue(self.uploaded)

    def test_mismatched_version(self):
        self.tag += "9"
        with self.assertRaisesRegex(ValueError, "match VERSION"):
            self.sign()
        self.assertFalse(self.calls)

    def test_untrusted(self):
        self.trusted = False
        with self.assertRaises(subprocess.CalledProcessError):
            self.sign()
        self.assertNotIn("/bin/sh", self.calls)

    def test_rejected(self):
        self.accepted = False
        with self.assertRaisesRegex(ValueError, "Apple"):
            self.sign()
        self.assertFalse(self.uploaded)

    def test_draft_replaced_while_waiting(self):
        self.replace_draft = True
        with self.assertRaisesRegex(ValueError, "Draft changed"):
            self.sign()
        self.assertFalse(self.uploaded)

    def test_published_or_populated(self):
        for published, assets in [(True, []), (False, ["existing"])]:
            self.draft.update(isDraft=not published, assets=assets)
            with self.assertRaisesRegex(ValueError, "empty draft"):
                self.sign()
        self.assertFalse(self.calls)


if __name__ == "__main__":
    unittest.main()
