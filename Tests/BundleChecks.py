"""Compare one app with the reviewed signed payload, without running it."""

import argparse
import hashlib
from pathlib import Path
import stat


EXECUTABLES = {
    "Sky Paste.app": "Contents/MacOS/SkyPaste",
    "Offline Clipboard.app": "Contents/MacOS/OfflineClipboard",  # Retained previews
}


def check_bundle(app, manifest, executable_sha256):
    executable = EXECUTABLES.get(app.name)
    if executable is None or not stat.S_ISDIR(app.lstat().st_mode):
        raise SystemExit("Expected the app bundle itself, without a symlink")
    files = {executable, "Contents/Info.plist", "Contents/_CodeSignature/CodeResources"}
    directories = {"Contents", "Contents/MacOS", "Contents/_CodeSignature"}
    if app.name == "Sky Paste.app":
        directories.update({"Contents/Helpers", "Contents/Resources"})
        files.update({
            "Contents/Helpers/SkyPasteCapture",
            "Contents/Helpers/SkyPasteCaptureLimiter",
            "Contents/Resources/Assets.car",
            "Contents/Resources/SkyPaste.icns",
        })
    # Read only the signed app entries. Never follow paths supplied by the manifest.
    prefix = f"Signed/{app.name}/"
    expected = {}
    for line in manifest.read_text().splitlines():
        digest, _, name = line.partition("  ")
        if name.startswith(prefix):
            relative = name[len(prefix):]
            if relative not in files or relative in expected:
                raise SystemExit("Unexpected or duplicate signed app entry in SHA256SUMS")
            expected[relative] = digest
    if expected.keys() != files or expected[executable] != executable_sha256:
        raise SystemExit("Incomplete manifest or wrong signed executable digest")

    for directory in [".", *sorted(directories)]:
        for entry in (app / directory).iterdir():
            name = entry.relative_to(app).as_posix()
            mode = entry.lstat().st_mode
            if name in directories and stat.S_ISDIR(mode):
                continue
            if name not in files or not stat.S_ISREG(mode):
                raise SystemExit("Unexpected bundle entry, symlink or file type")
            if (name == executable or name.startswith("Contents/Helpers/")) and not mode & stat.S_IXUSR:
                raise SystemExit("Bundle executable lacks owner execute permission")
            if hashlib.sha256(entry.read_bytes()).hexdigest() != expected.pop(name):
                raise SystemExit(f"SHA-256 mismatch for {name}")
    if expected:
        raise SystemExit("Missing signed bundle files")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("manifest", type=Path, help="Trusted candidate SHA256SUMS")
    parser.add_argument("executable_sha256", help="Signed executable SHA-256 from the receipt")
    args = parser.parse_args()
    try:
        check_bundle(args.app, args.manifest, args.executable_sha256)
    except OSError as error:
        raise SystemExit(f"Cannot inspect bundle or manifest: {error.strerror}")
    print("Bundle layout and file hashes match. Signature trust was not evaluated.")
