"""Lay out the app and Applications link without automating Finder."""

from pathlib import Path
import subprocess
import sys
import tempfile

import dmgbuild
from ds_store import DSStore
from mac_alias import bookmark


def build(archive, image):
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        app = root / "Winch.app"
        subprocess.run(["ditto", "-x", "-k", archive, root], check=True)
        subprocess.run(["swift", "scripts/DiskImage.swift", root], check=True)
        # dmgbuild combines install.png and install@2x.png into one HiDPI TIFF.
        positions = {
            "Winch.app": (178, 194), "Applications": (482, 194),
            # Keep metadata clear of the artwork when Finder shows hidden files.
            ".background.tiff": (178, 600), ".VolumeIcon.icns": (482, 600),
        }

        def remember_volume(mount_point, options):
            nonlocal volume
            volume = Path(mount_point)

        def fix_background_bookmark(event):
            if event["type"] == "operation::finished" and event["operation"] == "dsstore::create":
                # mac_alias defaults to an internal drive, which prevents Tahoe
                # from resolving the background on a mounted disk image.
                with DSStore.open(str(volume / ".DS_Store"), "r+") as store:
                    reference = store["."]["pBBk"]
                    properties = reference[bookmark.kBookmarkVolumeProperties]
                    flags = (bookmark.kCFURLVolumeIsLocal | bookmark.kCFURLVolumeIsReadOnly |
                             bookmark.kCFURLVolumeIsEjectable | bookmark.kCFURLVolumeIsRemovable |
                             bookmark.kCFURLVolumeIsDiskImage)
                    properties.bytes = flags.to_bytes(8, "little") + properties.bytes[8:]
                    store["."]["pBBk"] = reference

        volume = None
        dmgbuild.build_dmg(str(image), "Winch", settings={
            "create_hook": remember_volume,
            "format": "UDZO",
            "files": [str(app)],
            "symlinks": {"Applications": "/Applications"},
            "icon": str(app / "Contents/Resources/Winch.icns"),
            "background": str(root / "install.png"),
            # Match the artwork plus Finder's title bar. Path and status bars are hidden.
            "window_rect": ((180, 160), (660, 408 + 32)),
            "icon_locations": positions,
            "icon_size": 108,
            "text_size": 14,
        }, callback=fix_background_bookmark)

        # Finder metadata must not change the app's signature.
        mount = root / "mounted"
        mount.mkdir()
        subprocess.run(["hdiutil", "attach", "-readonly", "-nobrowse", "-mountpoint", mount, image], check=True)
        try:
            subprocess.run(["codesign", "--verify", "--deep", "--strict", mount / "Winch.app"], check=True)
            if (mount / "Applications").resolve() != Path("/Applications").resolve():
                raise ValueError("Invalid Applications target")
            with DSStore.open(str(mount / ".DS_Store"), "r") as store:
                if not (mount / ".background.tiff").is_file() or store["."]["icvp"]["backgroundType"] != 2:
                    raise ValueError("Missing Finder background")
                properties = store["."]["pBBk"][bookmark.kBookmarkVolumeProperties]
                flags = int.from_bytes(properties.bytes[:8], "little")
                if not flags & bookmark.kCFURLVolumeIsDiskImage or flags & bookmark.kCFURLVolumeIsInternal:
                    raise ValueError("Finder background bookmark points to the wrong drive type")
                for name, position in positions.items():
                    if store[name]["Iloc"] != position:
                        raise ValueError(f"Incorrect position for {name}")
        finally:
            subprocess.run(["hdiutil", "detach", mount], check=True)


if __name__ == "__main__":
    build(Path(sys.argv[1]), Path(sys.argv[2]))
