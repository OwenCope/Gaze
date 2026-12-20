#!/usr/bin/env python3
"""Package an existing signed Gaze app with a Retina Finder background.

Staged root shows exactly two icons -- Gaze.app top left, Applications bottom right -- over the
amber background from artwork.py (the words, and Owen's loop arrow between the two). Applications
is a Finder alias to /Applications wearing Gaze's white folder with the orange App Store sign
(applications-alias.swift): only an alias can carry its own icon. LICENSE/README never ship
at the root; if ever added they belong in a docs subfolder so the root
still shows two icons."""

import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile

import dmgbuild
import time
from ds_store import DSStore

from artwork import (APPLICATIONS_ICON, ICON_LOCATIONS, ICON_SIZE, INSTALLER_DMG_ICON_SIZE, INSTALLER_DMG_ICONS,
                     INSTALLER_DMG_WINDOW, TITLE_BAR, WINDOW_SIZE, installer_window, render)

ROOT = Path(__file__).resolve().parents[3]


def run(*command, capture=False):
    result = subprocess.run(command, check=True, capture_output=capture)
    return result.stdout if capture else None


def notarize_bundle(bundle, profile):
    """Notarizes an app on its own and staples its ticket, so it stays trusted after it leaves
    the DMG and without a network connection. The DMG's own ticket only travels with the DMG."""
    if subprocess.run(["xcrun", "stapler", "validate", str(bundle)], capture_output=True).returncode == 0:
        return
    print(f"Notarizing {bundle.name}…", flush=True)
    with tempfile.TemporaryDirectory(prefix=".gaze-notarize-") as scratch:
        archive = Path(scratch) / f"{bundle.stem}.zip"
        run("/usr/bin/ditto", "-c", "-k", "--keepParent", str(bundle), str(archive))
        try:
            result = json.loads(run("xcrun", "notarytool", "submit", str(archive), "--keychain-profile", profile,
                                    "--wait", "--output-format", "json", capture=True))
        except subprocess.CalledProcessError as exc:
            raise RuntimeError(f"Notarization submit failed for {bundle.name}; check --notary-profile: {exc}") from exc
    if result.get("status") != "Accepted":
        raise RuntimeError(f"Notarization of {bundle.name} was not accepted: {result.get('id')}")
    run("xcrun", "stapler", "staple", str(bundle))
    run("xcrun", "stapler", "validate", str(bundle))


def digest(path):
    with path.open("rb") as stream:
        value = hashlib.sha256()
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(chunk)
    return value.hexdigest()


def check_applications_alias(alias):
    """The shortcut is an alias to /Applications that carries its own icon."""
    if alias.is_symlink() or not alias.is_file():
        raise RuntimeError("Applications shortcut is not an alias file")
    data = alias.read_bytes()
    if not data.startswith(b"book") or b"Applications" not in data:
        raise RuntimeError("Applications shortcut does not point at /Applications")
    info = bytes.fromhex(run("/usr/bin/xattr", "-px", "com.apple.FinderInfo", str(alias), capture=True)
                         .decode().replace(" ", "").replace("\n", ""))
    flags = int.from_bytes(info[8:10], "big")
    if not flags & 0x8000 or not flags & 0x0400:
        raise RuntimeError("Applications shortcut lost its alias or custom-icon flag")
    run("/usr/bin/xattr", "-p", "com.apple.ResourceFork", str(alias), capture=True)


def make_applications_alias(directory):
    directory.mkdir(parents=True, exist_ok=True)
    alias = directory / "Applications"
    run("/usr/bin/swift", str(Path(__file__).resolve().parent / "applications-alias.swift"),
        str(alias), str(APPLICATIONS_ICON))
    check_applications_alias(alias)
    return alias


def verify_image(image, executable_hash, installer=False):
    run("/usr/bin/hdiutil", "verify", str(image))
    with tempfile.TemporaryDirectory(prefix="gaze-dmg-mount-") as scratch:
        mount = Path(scratch) / "volume"
        mounted = False
        try:
            run("/usr/bin/hdiutil", "attach", "-readonly", "-nobrowse", "-noautoopen",
                "-mountpoint", str(mount), str(image))
            mounted = True
            # With the installer, Gaze.app waits in a hidden folder for it to copy.
            app = mount / ".gaze/Gaze.app" if installer else mount / "Gaze.app"
            run("/usr/bin/codesign", "--verify", "--deep", "--strict", str(app))
            if digest(app / "Contents/MacOS/Gaze") != executable_hash:
                raise RuntimeError("The packaged executable differs from the input app")
            if installer:
                # Gaze.app rides along hidden; Install Gaze is the one thing Finder shows.
                run("/usr/bin/codesign", "--verify", "--deep", "--strict", str(mount / "Install Gaze.app"))
                visible = {p.name for p in mount.iterdir() if not p.name.startswith(".")}
                expected, icons, size = {"Install Gaze.app"}, INSTALLER_DMG_ICONS, INSTALLER_DMG_ICON_SIZE
            else:
                check_applications_alias(mount / "Applications")
                visible = {p.name for p in mount.iterdir() if not p.name.startswith(".")}
                expected, icons, size = {"Gaze.app", "Applications"}, ICON_LOCATIONS, ICON_SIZE
            if visible != expected:
                raise RuntimeError(f"Unexpected visible files: {sorted(visible)}")
            if not (mount / ".DS_Store").is_file():
                raise RuntimeError("Pinned Finder layout missing: .DS_Store was not written")
            with DSStore.open(str(mount / ".DS_Store"), "r") as store:
                view = store["."]["icvp"]
                window = store["."]["bwsp"]
                if view["backgroundType"] != 2 or view["iconSize"] != size:
                    raise RuntimeError("Finder background or icon size was not saved")
                if window["ShowSidebar"] or window["ShowToolbar"]:
                    raise RuntimeError("Unexpected Finder sidebar or toolbar")
                for name, position in icons.items():
                    if tuple(store[name]["Iloc"]) != position:
                        raise RuntimeError(f"Wrong Finder position for {name}")
            background_image = mount / ".background.tiff"
            if not background_image.is_file() or background_image.stat().st_size == 0:
                raise RuntimeError("Retina background missing; refusing white fallback")
        finally:
            if mounted:
                run("/usr/bin/hdiutil", "detach", str(mount))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, default=ROOT / "build/release/Gaze.app")
    parser.add_argument("--output-dir", type=Path, default=ROOT / "build/installers")
    parser.add_argument("--local-preview", action="store_true",
                        help="Create a local design candidate; not a cleared distribution build")
    parser.add_argument("--notary-profile", help="Keychain profile for Apple notarization; required for release")
    parser.add_argument("--skip-model-clearance", action="store_true",
                        help="Make the release without the model/asset clearance check (the owner's choice, per build)")
    parser.add_argument("--classic", action="store_true",
                        help="Finder's own window (Gaze and an Applications alias) instead of the Install Gaze app")
    args = parser.parse_args()
    app = args.app.resolve(strict=True)
    if app.name != "Gaze.app":
        parser.error("The input app must be named Gaze.app")
    metadata = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    if metadata.get("CFBundleIdentifier") != "com.gazeunlock.Gaze":
        parser.error("Unexpected app bundle identifier")
    binary = app / "Contents/MacOS/Gaze"
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", str(app))
    architecture = run("/usr/bin/lipo", "-archs", str(binary), capture=True).decode().strip()
    # Distribution supports both Apple Silicon and Intel Macs.
    if not args.local_preview:
        if "arm64" not in architecture.split():
            parser.error("Missing arm64 slice")
        if "x86_64" not in architecture.split():
            parser.error("Missing x86_64 slice")
    version = metadata["CFBundleShortVersionString"]
    if any(c not in "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ.-" for c in version):
        parser.error("Version contains characters unsuitable for a filename")

    authority = None
    if not args.local_preview:
        if args.skip_model_clearance:
            print("! Model/asset clearance skipped for this release (--skip-model-clearance).", flush=True)
        else:
            run("python3", str(ROOT / "Tools/Release/ModelClearance/validate.py"))
        if not args.notary_profile:
            parser.error("A --notary-profile is required to notarize the release DMG")
        notarize_bundle(app, args.notary_profile)
        run("bash", str(ROOT / "Tools/Release/verify.sh"), str(app))
        signature = subprocess.run(["/usr/bin/codesign", "-dv", "--verbose=4", str(app)],
                                   capture_output=True, text=True, check=True).stderr
        authority = next(line.removeprefix("Authority=") for line in signature.splitlines()
                         if line.startswith("Authority=Developer ID Application: "))

    output_dir = args.output_dir.resolve()
    output_dir.mkdir(parents=True, exist_ok=True)
    suffix = "-local-preview" if args.local_preview else ""
    image = output_dir / f"Gaze-{version}-{architecture.replace(' ', '-')}{suffix}.dmg"
    if image.exists():
        parser.error(f"Output already exists; choose a fresh --output-dir: {image}")
    artwork_dir = output_dir / "artwork"
    render(artwork_dir)
    # The Retina dune art; fail rather than shipping a white/empty fallback.
    background = artwork_dir / "background.png"
    for candidate in (background, artwork_dir / "background.png"):
        if not candidate.is_file() or candidate.stat().st_size == 0:
            raise RuntimeError(f"Background missing: {candidate}; refusing fallback")
    executable_hash = digest(binary)
    installer = None
    if args.classic:
        applications = make_applications_alias(artwork_dir / "applications")
    else:
        # Install Gaze: Owen's design 1:1, signed like the Gaze.app it carries.
        run("bash", str(ROOT / "Tools/Release/Installer/build.sh"), str(app), str(artwork_dir))
        installer = artwork_dir / "Install Gaze.app"
        if authority:
            notarize_bundle(installer, args.notary_profile)
        background = installer_window(artwork_dir)

    def check_copied_app(mount_point, _options):
        copied = Path(mount_point) / "Gaze.app"
        run("/usr/bin/codesign", "--verify", "--deep", "--strict", str(copied))
        if digest(copied / "Contents/MacOS/Gaze") != executable_hash:
            raise RuntimeError("App copy failed; refusing to finish the DMG")
        if installer:
            # Out of Finder's sight, there for Install Gaze to copy. A folder whose name starts
            # with a dot, not the hidden flag: on the image's HFS+ that flag is Finder information
            # on the bundle itself, and codesign --strict refuses it.
            folder = Path(mount_point) / ".gaze"
            folder.mkdir()
            copied.rename(folder / "Gaze.app")

    # Root stages exactly Gaze.app + Applications; docs (LICENSE/README) stay
    # out of the root so Finder keeps the two-icon drag layout. Window size,
    # icon positions, icon size and text size below match the supreme art in
    # artwork.py (imported, not forked) so the layout survives remount; verify_image re-checks them on mount.
    settings = {
        "format": "UDZO", "filesystem": "HFS+", "compression_level": 9,
        # ditto copies the alias with its resource fork, so its icon survives.
        "files": [str(app), str(installer)] if installer else [str(app), str(applications)], "symlinks": {},
        "background": str(background),
        # The window is the picture plus Finder's title bar, so the whole picture shows and
        # nothing scrolls.
        "window_rect": ((180, 140), (lambda w, h: (w, h + TITLE_BAR))(*(INSTALLER_DMG_WINDOW if installer else WINDOW_SIZE))),
        "icon_locations": INSTALLER_DMG_ICONS if installer else ICON_LOCATIONS,
        "icon_size": INSTALLER_DMG_ICON_SIZE if installer else ICON_SIZE, "text_size": 16,
        "default_view": "icon-view", "include_list_view_settings": False,
        "show_status_bar": False, "show_tab_view": False, "show_toolbar": False,
        "show_pathbar": False, "show_sidebar": False,
        "show_icon_preview": False, "show_item_info": False,
        "arrange_by": None, "create_hook": check_copied_app,
    }
    icon = app / "Contents/Resources/AppIcon.icns"
    if icon.is_file():
        settings["badge_icon"] = str(icon)
    elif not args.local_preview:
        parser.error("Release DMG requires Contents/Resources/AppIcon.icns for the volume icon")

    with tempfile.TemporaryDirectory(prefix=".gaze-package-", dir=output_dir) as scratch:
        staged = Path(scratch) / image.name
        print("Creating Gaze disk image…", flush=True)
        # A unique volume name per build. Finder finds the background through an alias
        # that names the volume; if an older "Gaze" disk is still mounted, this one
        # mounts as "Gaze 1", the alias resolves to the old disk and the window opens
        # white. It also stops Finder reusing a cached window from a previous build.
        volume = f"Gaze {version} ({time.strftime('%m%d-%H%M')})"
        dmgbuild.build_dmg(str(staged), volume, settings=settings)
        verify_image(staged, executable_hash, installer=installer is not None)
        if authority:
            try:
                run("/usr/bin/codesign", "--sign", authority, "--timestamp", str(staged))
            except subprocess.CalledProcessError as exc:
                raise RuntimeError(f"DMG Developer ID signing failed: {exc}") from exc
            signature = subprocess.run(["/usr/bin/codesign", "-dv", "--verbose=4", str(staged)],
                                       capture_output=True, text=True, check=True).stderr
            if "Authority=Developer ID Application: " not in signature:
                raise RuntimeError("DMG signature is not Developer ID Application; no image written")
            if "Timestamp=" not in signature:
                raise RuntimeError("DMG signature has no secure timestamp; no image written")
            try:
                result = json.loads(run("xcrun", "notarytool", "submit", str(staged),
                                        "--keychain-profile", args.notary_profile,
                                        "--wait", "--output-format", "json", capture=True))
            except subprocess.CalledProcessError as exc:
                raise RuntimeError(f"Notarization submit failed; check --notary-profile: {exc}") from exc
            if result.get("status") != "Accepted":
                raise RuntimeError(f"Notarization was not accepted: {result.get('id')}")
            try:
                run("xcrun", "stapler", "staple", str(staged))
                run("xcrun", "stapler", "validate", str(staged))
            except subprocess.CalledProcessError as exc:
                raise RuntimeError(f"Notarization staple failed; no image written: {exc}") from exc
            run("/usr/bin/codesign", "--verify", "--strict", str(staged))
            run("/usr/sbin/spctl", "--assess", "--type", "open", "--context",
                "context:primary-signature", "--verbose=2", str(staged))
        staged.rename(image)

    checksum = digest(image)
    (output_dir / (image.name + ".sha256")).write_text(f"{checksum}  {image.name}\n")
    receipt = {
        "createdUTC": datetime.now(timezone.utc).isoformat(), "dmg": str(image),
        "sha256": checksum, "bytes": image.stat().st_size,
        "app": str(app), "executableSHA256": executable_hash,
        "version": version, "architecture": architecture,
        "minimumMacOS": metadata["LSMinimumSystemVersion"],
        "distributionReady": not args.local_preview,
        "verification": "Image checksum, mounted app signature and executable hash, Applications link, Finder layout and Retina background passed",
        "visualInspection": "Background artwork only; live Finder appearance not checked by this script",
    }
    (output_dir / (image.name + ".json")).write_text(json.dumps(receipt, indent=2) + "\n")
    print(f"{'LOCAL PREVIEW — not cleared for sharing' if args.local_preview else 'NOTARIZED DMG'}: {image}")


if __name__ == "__main__":
    main()
