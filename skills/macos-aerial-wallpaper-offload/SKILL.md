---
name: macos-aerial-wallpaper-offload
description: "Use when moving macOS Aerial wallpaper downloads/assets off the internal SSD to an external drive without reformatting it. Implements the working APFS sparsebundle mount plus Aerial downloader tmp symlink pattern."
version: 1.1.0
author: Hermes Agent
license: MIT
platforms: [macos]
metadata:
  hermes:
    tags: [macos, wallpaper, aerials, storage, external-drive, sparsebundle, apfs]
    category: apple
    related_skills: [macos-storage-management]
    homepage: https://github.com/gnahz/macos-aerial-wallpaper-offload
    registry: https://skills.sh/gnahz/macos-aerial-wallpaper-offload/skills/macos-aerial-wallpaper-offload
---

# macOS Aerial Wallpaper Offload

## Overview

Use this skill when a macOS user wants to move Apple Aerial wallpaper assets off the built-in SSD onto an external drive **without reformatting the external drive**.

The working pattern is:

1. Keep the external drive as-is, even if it is Mac OS Extended / HFS+.
2. Create an **APFS sparsebundle** on that external drive.
3. Mount the sparsebundle directly at:

   ```text
   ~/Library/Application Support/com.apple.wallpaper/aerials
   ```

4. Replace the Aerial downloader temp folder with a symlink into the mounted APFS volume:

   ```text
   ~/Library/Containers/com.apple.wallpaper.extension.aerials/Data/tmp
   -> ~/Library/Application Support/com.apple.wallpaper/aerials/.tmp
   ```

The temp symlink is required because Apple downloads into the container tmp folder and then finalizes the asset into `aerials/videos`. The final `rename()` must stay on one filesystem.

## When to Use

Use this when:

- The user has limited internal SSD space on macOS.
- The user has a mounted external drive under `/Volumes/<ExternalDrive>`.
- The external drive may be HFS+/Mac OS Extended and should **not** be reformatted.
- The user specifically wants to offload macOS Aerial wallpaper video assets.
- Previous simple symlink attempts failed with sandbox denial or `NSCocoaErrorDomain (512)`.

Do **not** use this for:

- `/System/Library` or sealed system assets.
- A generic cache folder where a simple symlink is already safe.
- Moving the entire `~/Library` or user home directory.
- Systems where the user is not willing to keep the external drive mounted when using/downloading Aerial wallpapers.

## Key Paths

```bash
AERIALS="$HOME/Library/Application Support/com.apple.wallpaper/aerials"
VIDEOS="$AERIALS/videos"
TMP="$HOME/Library/Containers/com.apple.wallpaper.extension.aerials/Data/tmp"
```

The sparsebundle can live anywhere on the external volume, commonly:

```bash
IMG="/Volumes/<ExternalDrive>/WallpaperAerials-APFS.sparsebundle"
```

## Working Setup

Use the included setup script when available:

```bash
EXTERNAL_VOLUME="/Volumes/<ExternalDrive>" ./scripts/setup-macos-aerials-offload.sh
```

Optional:

```bash
IMAGE_SIZE="500g" IMAGE_NAME="WallpaperAerials-APFS" EXTERNAL_VOLUME="/Volumes/<ExternalDrive>" ./scripts/setup-macos-aerials-offload.sh
```

The setup script performs these steps:

1. Quits System Settings and stops wallpaper-related agents if possible.
2. Creates an APFS sparsebundle on the external drive:

   ```bash
   hdiutil create -type SPARSEBUNDLE -size "$IMAGE_SIZE" -fs APFS -volname WallpaperAerialsAPFS "$IMG"
   ```

3. Temporarily attaches the image and copies the existing `aerials` contents into it with metadata preservation.
4. Moves the original local `aerials` directory to an external backup folder.
5. Recreates the original path as an empty mount point.
6. Attaches the APFS sparsebundle at the original path:

   ```bash
   hdiutil attach "$IMG" -mountpoint "$AERIALS" -owners on -nobrowse
   ```

7. Creates:

   ```bash
   mkdir -p "$AERIALS/videos" "$AERIALS/thumbnails" "$AERIALS/.tmp"
   chmod 700 "$AERIALS/.tmp"
   ```

8. Replaces only the temp directory with a symlink:

   ```bash
   mv "$TMP" "$TMP.localbak.$(date +%Y%m%d-%H%M%S)"
   ln -s "$AERIALS/.tmp" "$TMP"
   ```

9. Installs a LaunchAgent to remount the sparsebundle after login.
10. Runs a same-filesystem rename test.

## Verification

Always verify after setup:

```bash
mount | grep -F " on $AERIALS "
df -h "$AERIALS"
ls -ld "$TMP"
```

Then run the Python rename test:

```bash
python3 - <<'PY'
import os, tempfile
from pathlib import Path
srcdir = Path.home() / "Library/Containers/com.apple.wallpaper.extension.aerials/Data/tmp"
dstdir = Path.home() / "Library/Application Support/com.apple.wallpaper/aerials/videos"
srcdir.mkdir(parents=True, exist_ok=True)
dstdir.mkdir(parents=True, exist_ok=True)
print("src st_dev:", os.stat(srcdir).st_dev)
print("dst st_dev:", os.stat(dstdir).st_dev)
fd, src = tempfile.mkstemp(dir=srcdir, prefix=".rename-test-", suffix=".tmp")
os.close(fd)
dst = dstdir / ".rename-test-final"
try:
    os.rename(src, dst)
    print("rename tmp -> videos: OK")
finally:
    if os.path.exists(src):
        os.unlink(src)
    if dst.exists():
        dst.unlink()
PY
```

Expected result:

```text
src st_dev: <same number>
dst st_dev: <same number>
rename tmp -> videos: OK
```

## Failure Modes This Avoids

### Direct symlink to external drive

Do not use:

```text
aerials/videos -> /Volumes/<ExternalDrive>/...
```

`WallpaperAerialsExtension` is sandboxed and may deny access to the resolved `/Volumes/...` target.

### HFS+ sparsebundle

An HFS+ sparsebundle can mount, but Aerial download finalization can fail because Apple queries APFS/cache/purgeable-file semantics.

Look for logs like:

```text
GetAPFSVolumeRole error
Failed to mark ... purgeable: NSPOSIXErrorDomain Code=25
Unable to write data to disk: NSCocoaErrorDomain (512)
```

### APFS sparsebundle without tmp symlink

Mounting APFS at `aerials` is not sufficient if `Data/tmp` remains on the internal SSD. The final move crosses filesystems and fails with `EXDEV` / errno 18.

## Log Diagnostics

Useful log query:

```bash
log show --last 30m --style compact \
  --predicate '(process CONTAINS[c] "Wallpaper" OR process CONTAINS[c] "mobileasset" OR eventMessage CONTAINS[c] "aerial" OR eventMessage CONTAINS[c] "wallpaper") && (eventMessage CONTAINS[c] "error" OR eventMessage CONTAINS[c] "deny" OR eventMessage CONTAINS[c] "permission" OR eventMessage CONTAINS[c] "download" OR eventMessage CONTAINS[c] "Unable to write data" OR eventMessage CONTAINS[c] "ETag" OR eventMessage CONTAINS[c] "purgeable")'
```

## Rollback

Use the included rollback script:

```bash
EXTERNAL_VOLUME="/Volumes/<ExternalDrive>" ./scripts/rollback-macos-aerials-offload.sh
```

Manual rollback outline:

```bash
AERIALS="$HOME/Library/Application Support/com.apple.wallpaper/aerials"
TMP="$HOME/Library/Containers/com.apple.wallpaper.extension.aerials/Data/tmp"

killall WallpaperAerialsExtension WallpaperAgent WallpaperVideoExtension idleassetsd 2>/dev/null || true

if [[ -L "$TMP" ]]; then
  rm "$TMP"
fi
BACKUP=$(ls -td "$TMP.localbak."* 2>/dev/null | head -1 || true)
if [[ -n "$BACKUP" ]]; then
  mv "$BACKUP" "$TMP"
else
  mkdir -p "$TMP"
  chmod 700 "$TMP"
fi

hdiutil detach "$AERIALS" 2>/dev/null || true
# Restore latest aerials.localbak.* backup from the external backup folder.
```

## Crash caveat observed on macOS 26.5.1

On at least one macOS 26.5.1 system, replacing `~/Library/Containers/com.apple.wallpaper.extension.aerials/Data/tmp` with a symlink to `aerials/.tmp` made the same-filesystem rename test pass, but caused `WallpaperAerialsExtension` to crash during sandbox initialization:

```text
libsystem_secinit.dylib
failed integrity checks for container at ~/Library/Containers/com.apple.wallpaper.extension.aerials/Data: Invalid argument
Wallpaper Timeline: Acquire Wallpaper: NSCocoaErrorDomain (4099)
```

Diagnostic command:

```bash
log show --last 2m --style compact \
  --predicate '(process CONTAINS[c] "Wallpaper" OR process CONTAINS[c] "ReportCrash" OR eventMessage CONTAINS[c] "aerial" OR eventMessage CONTAINS[c] "wallpaper") && (eventMessage CONTAINS[c] "failed integrity" OR eventMessage CONTAINS[c] "NSCocoaErrorDomain (4099)" OR eventMessage CONTAINS[c] "Too many corpses")'
```

If this happens, use the reload-safe helper instead of leaving `Data/tmp` permanently local:

```bash
AERIALS="$HOME/Library/Application Support/com.apple.wallpaper/aerials" \
TMP="$HOME/Library/Containers/com.apple.wallpaper.extension.aerials/Data/tmp" \
~/bin/reload-wallpaper-aerials-extension-for-offload.sh
```

The helper intentionally performs this order:

1. Remove `Data/tmp` if it is a symlink.
2. Recreate `Data/tmp` as a real local directory.
3. Reload `WallpaperAerialsExtension` / `WallpaperAgent` while `Data/tmp` is real so `libsystem_secinit` container-integrity checks pass.
4. Wait until `WallpaperAerialsExtension` is running and no fresh `failed integrity checks` / `NSCocoaErrorDomain (4099)` logs appear.
5. Move aside the temporary local `Data/tmp` directory and recreate the symlink:

   ```text
   Data/tmp -> ~/Library/Application Support/com.apple.wallpaper/aerials/.tmp
   ```

This keeps the same-filesystem final-rename fix while avoiding a pre-existing `Data/tmp` symlink during extension sandbox startup. If the extension does not start within the wait window, the helper leaves `Data/tmp` as a real directory and exits non-zero rather than restoring a symlink before integrity has been proven clean.

The setup script copies this helper to:

```text
~/bin/reload-wallpaper-aerials-extension-for-offload.sh
```

The LaunchAgent mount helper runs it only immediately after a fresh sparsebundle attach, not on every 30-second LaunchAgent tick.

## Common Pitfalls

1. **Mounting only `videos`.** This leaves manifest/thumbnails/metadata elsewhere and still splits the download workflow.
2. **Mounting `aerials` but not moving `Data/tmp`.** The final rename still crosses filesystems.
3. **Using an HFS+ internal image.** Use APFS inside the sparsebundle even if the host external drive is HFS+.
4. **Replacing the whole app container.** Do not replace `~/Library/Containers/com.apple.wallpaper.extension.aerials/Data`; only replace `Data/tmp`.
5. **Forgetting LaunchAgent remount.** If the sparsebundle is not mounted after login, the wallpaper extension sees an ordinary empty/local mountpoint or fails.
6. **Deleting backups too early.** Keep the local `tmp.localbak.*` and external `aerials.localbak.*` backup until download, playback, and reboot/login remount have been verified.

## Verification Checklist

- [ ] External volume is mounted.
- [ ] Sparsebundle exists on the external volume.
- [ ] `mount` shows APFS mounted at `~/Library/Application Support/com.apple.wallpaper/aerials`.
- [ ] `Data/tmp` is a symlink to `aerials/.tmp`.
- [ ] Python rename test reports same `st_dev` and `rename tmp -> videos: OK`.
- [ ] A new Aerial wallpaper download succeeds from System Settings.
- [ ] Reboot/login remount works through LaunchAgent.
- [ ] Rollback script path and backup locations are known.
