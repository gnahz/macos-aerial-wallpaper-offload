# macOS Aerial Wallpaper Offload

Move macOS Aerial wallpaper assets off the internal SSD without reformatting the external drive.

This is the tested working pattern:

1. Store an **APFS sparsebundle** on an external drive, even if the external drive itself is HFS+/Mac OS Extended.
2. Mount that sparsebundle directly at:

   ```text
   ~/Library/Application Support/com.apple.wallpaper/aerials
   ```

3. Replace the Aerial downloader temp folder with a symlink into the same mounted APFS filesystem:

   ```text
   ~/Library/Containers/com.apple.wallpaper.extension.aerials/Data/tmp
   -> ~/Library/Application Support/com.apple.wallpaper/aerials/.tmp
   ```

The temp-folder symlink is the key part. Apple downloads Aerial assets into the app container temp folder and then performs a final rename/move into `aerials/videos`. `rename()` requires source and destination to be on the same filesystem. Mounting only `aerials` fixes APFS/purgeable-file behavior but still fails unless `Data/tmp` also resolves into that same mounted filesystem.

## Tested environment

- macOS 26.x
- External HDD formatted Mac OS Extended / HFS+
- APFS sparsebundle stored as a normal file/package on that external HDD
- Sparsebundle mounted at `~/Library/Application Support/com.apple.wallpaper/aerials`
- Aerial downloader temp directory symlinked to `aerials/.tmp`

## Why simpler approaches failed

| Approach | Result |
|---|---|
| Symlink `aerials/videos` to `/Volumes/...` | Failed because `WallpaperAerialsExtension` sandbox resolved/denied the external path. |
| HFS+ sparsebundle mounted at `aerials` | Failed because Apple Aerial download finalization expects APFS/cache/purgeable-file semantics. |
| APFS sparsebundle mounted at `aerials` only | Failed because temp files remained on the internal SSD and final rename crossed filesystems (`EXDEV`, errno 18). |
| APFS sparsebundle mounted at `aerials` plus `Data/tmp -> aerials/.tmp` | Worked. |

Typical log symptoms before the final fix:

```text
WallpaperAerialsExtension ... Unable to write data to disk: NSCocoaErrorDomain (512)
WallpaperAerialsExtension ... Could not update ETag: NSPOSIXErrorDomain (2)
```

Cross-device rename reproduction:

```text
rename tmp -> mounted videos: FAILED errno=18 Cross-device link
```

After symlinking `Data/tmp` into `aerials/.tmp`, the expected verification is:

```text
src st_dev == dst st_dev
rename tmp -> videos: OK
```

## Install

Clone this repo, then run:

```bash
cd macos-aerial-wallpaper-offload
EXTERNAL_VOLUME="/Volumes/<ExternalDrive>" ./skills/macos-aerial-wallpaper-offload/scripts/setup-macos-aerials-offload.sh
```

Optional environment variables:

```bash
EXTERNAL_VOLUME="/Volumes/<ExternalDrive>"   # required unless you edit the script
IMAGE_SIZE="500g"                            # default: 500g max, sparsebundle grows as used
IMAGE_NAME="WallpaperAerials-APFS"           # default
```

The script will:

- locate `~/Library/Application Support/com.apple.wallpaper/aerials`
- create an APFS sparsebundle on the external volume
- copy existing Aerial assets into the sparsebundle
- back up the original local `aerials` folder onto the external drive
- mount the sparsebundle at the original `aerials` path
- create `aerials/.tmp`
- replace `~/Library/Containers/com.apple.wallpaper.extension.aerials/Data/tmp` with a symlink to `aerials/.tmp`
- install a LaunchAgent that remounts the sparsebundle after login/external-drive remount
- run a Python same-filesystem rename test

## Verify manually

```bash
AERIALS="$HOME/Library/Application Support/com.apple.wallpaper/aerials"
TMP="$HOME/Library/Containers/com.apple.wallpaper.extension.aerials/Data/tmp"

mount | grep -F " on $AERIALS "
df -h "$AERIALS"
ls -ld "$TMP"
```

Run the rename test:

```bash
python3 - <<'PY'
import os, tempfile
from pathlib import Path
srcdir = Path.home() / "Library/Containers/com.apple.wallpaper.extension.aerials/Data/tmp"
dstdir = Path.home() / "Library/Application Support/com.apple.wallpaper/aerials/videos"
srcdir.mkdir(parents=True, exist_ok=True)
dstdir.mkdir(parents=True, exist_ok=True)
print("srcdir:", srcdir)
print("dstdir:", dstdir)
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

## Reload-safe WallpaperAerialsExtension startup

On macOS 26.5.1, `WallpaperAerialsExtension` can fail sandbox/container integrity checks if `Data/tmp` is already a symlink when the extension starts. The setup now installs a reload helper that uses this safer order:

1. Temporarily remove the `Data/tmp` symlink and recreate `Data/tmp` as a real local directory.
2. Reload `WallpaperAerialsExtension` / `WallpaperAgent`.
3. Wait until `WallpaperAerialsExtension` is running and no fresh integrity failures appear in logs.
4. Restore the offload symlink:

   ```text
   ~/Library/Containers/com.apple.wallpaper.extension.aerials/Data/tmp
   -> ~/Library/Application Support/com.apple.wallpaper/aerials/.tmp
   ```

Manual helper invocation:

```bash
AERIALS="$HOME/Library/Application Support/com.apple.wallpaper/aerials" \
TMP="$HOME/Library/Containers/com.apple.wallpaper.extension.aerials/Data/tmp" \
~/bin/reload-wallpaper-aerials-extension-for-offload.sh
```

## Rollback

```bash
EXTERNAL_VOLUME="/Volumes/<ExternalDrive>" ./skills/macos-aerial-wallpaper-offload/scripts/rollback-macos-aerials-offload.sh
```

Rollback will:

- stop wallpaper-related agents
- restore `Data/tmp` from the latest local backup, or recreate it as a real folder
- detach the sparsebundle mount
- restore the latest `aerials.localbak.*` backup from the external volume
- unload/remove the LaunchAgent

It does **not** delete the sparsebundle by default. Delete it manually only after confirming everything is restored:

```bash
rm -rf "/Volumes/<ExternalDrive>/WallpaperAerials-APFS.sparsebundle"
```

## Safety notes

- Do not reformat the external drive. The APFS filesystem is inside the sparsebundle only.
- Do not symlink `aerials/videos` directly to `/Volumes/...`; Apple sandboxing can deny it.
- Do not replace the whole protected container `Data` directory. Only `Data/tmp` is touched.
- If the external drive is not mounted at login, Aerial wallpaper downloads may fail until the LaunchAgent can mount the sparsebundle again.
- Keep backups until you have confirmed wallpapers work and reboot/login remount works.

## Hermes skill install

Install through the Hermes skills registry / skills.sh resolver:

```bash
hermes skills install skills-sh/gnahz/macos-aerial-wallpaper-offload/skills/macos-aerial-wallpaper-offload --category apple
```

Inspect without installing:

```bash
hermes skills inspect skills-sh/gnahz/macos-aerial-wallpaper-offload/skills/macos-aerial-wallpaper-offload
```

Registry detail page:

```text
https://skills.sh/gnahz/macos-aerial-wallpaper-offload/skills/macos-aerial-wallpaper-offload
```

You can also add this GitHub repo as a Hermes tap:

```bash
hermes skills tap add gnahz/macos-aerial-wallpaper-offload
```

Or install the single-file `SKILL.md` directly from raw GitHub if you do not need the helper scripts:

```bash
hermes skills install https://raw.githubusercontent.com/gnahz/macos-aerial-wallpaper-offload/main/skills/macos-aerial-wallpaper-offload/SKILL.md --name macos-aerial-wallpaper-offload --category apple
```
