#!/bin/zsh
set -euo pipefail

EXTERNAL_VOLUME="${EXTERNAL_VOLUME:-}"
IMAGE_SIZE="${IMAGE_SIZE:-500g}"
IMAGE_NAME="${IMAGE_NAME:-WallpaperAerials-APFS}"
VOLNAME="${VOLNAME:-WallpaperAerialsAPFS}"
BASE="$HOME/Library/Application Support/com.apple.wallpaper"
AERIALS="$BASE/aerials"
TMP="$HOME/Library/Containers/com.apple.wallpaper.extension.aerials/Data/tmp"
TS="$(date +%Y%m%d-%H%M%S)"

if [[ -z "$EXTERNAL_VOLUME" ]]; then
  echo "Set EXTERNAL_VOLUME, e.g.: EXTERNAL_VOLUME=\"/Volumes/My External Drive\" $0" >&2
  exit 2
fi
if [[ ! -d "$EXTERNAL_VOLUME" ]]; then
  echo "External volume is not mounted: $EXTERNAL_VOLUME" >&2
  exit 2
fi
if [[ ! -d "$BASE" ]]; then
  echo "Wallpaper support folder not found: $BASE" >&2
  exit 2
fi

IMG="$EXTERNAL_VOLUME/${IMAGE_NAME}.sparsebundle"
BACKUP_ROOT="$EXTERNAL_VOLUME/WallpaperAerials-backups"
MOUNT_SCRIPT="$HOME/bin/mount-wallpaper-aerials.sh"
LAUNCH_AGENT="$HOME/Library/LaunchAgents/local.wallpaper-aerials-mount.plist"

mkdir -p "$BACKUP_ROOT" "$HOME/bin" "$HOME/Library/LaunchAgents"

if [[ -L "$AERIALS" ]]; then
  echo "Refusing to operate: AERIALS is a symlink: $AERIALS -> $(readlink "$AERIALS")" >&2
  exit 2
fi

osascript -e 'quit app "System Settings"' 2>/dev/null || true
killall WallpaperAerialsExtension WallpaperAgent WallpaperVideoExtension idleassetsd 2>/dev/null || true

if [[ ! -e "$IMG" ]]; then
  echo "Creating APFS sparsebundle: $IMG ($IMAGE_SIZE)"
  hdiutil create -type SPARSEBUNDLE -size "$IMAGE_SIZE" -fs APFS -volname "$VOLNAME" "$IMG"
fi

if ! /sbin/mount | /usr/bin/grep -F " on $AERIALS " >/dev/null; then
  echo "Preparing sparsebundle contents..."
  TEMP_MOUNT="/Volumes/$VOLNAME"
  hdiutil attach "$IMG" -owners on -nobrowse >/dev/null
  if [[ ! -d "$TEMP_MOUNT" ]]; then
    echo "Expected temporary mount not found: $TEMP_MOUNT" >&2
    exit 1
  fi

  if [[ -d "$AERIALS" ]] && [[ -z "$(ls -A "$TEMP_MOUNT" 2>/dev/null || true)" ]]; then
    echo "Copying existing Aerials data into sparsebundle..."
    rsync -aE "$AERIALS/" "$TEMP_MOUNT/"
  fi

  hdiutil detach "$TEMP_MOUNT" >/dev/null

  if [[ -d "$AERIALS" ]]; then
    BACKUP="$BACKUP_ROOT/aerials.localbak.$TS"
    echo "Moving original Aerials folder to backup: $BACKUP"
    mv "$AERIALS" "$BACKUP"
  else
    rm -f "$AERIALS" 2>/dev/null || true
  fi

  mkdir -p "$AERIALS"
  echo "Mounting sparsebundle at: $AERIALS"
  hdiutil attach "$IMG" -mountpoint "$AERIALS" -owners on -nobrowse >/dev/null
else
  echo "Already mounted at: $AERIALS"
fi

mkdir -p "$AERIALS/videos" "$AERIALS/thumbnails" "$AERIALS/.tmp"
chmod 700 "$AERIALS/.tmp"
chown -R "$USER":staff "$AERIALS" 2>/dev/null || true

mkdir -p "$(dirname "$TMP")"
if [[ -L "$TMP" ]]; then
  CURRENT="$(readlink "$TMP")"
  if [[ "$CURRENT" != "$AERIALS/.tmp" ]]; then
    echo "Replacing existing tmp symlink: $TMP -> $CURRENT"
    rm "$TMP"
    ln -s "$AERIALS/.tmp" "$TMP"
  fi
elif [[ -e "$TMP" ]]; then
  TMP_BACKUP="$TMP.localbak.$TS"
  echo "Backing up tmp folder: $TMP_BACKUP"
  mv "$TMP" "$TMP_BACKUP"
  ln -s "$AERIALS/.tmp" "$TMP"
else
  ln -s "$AERIALS/.tmp" "$TMP"
fi

cat > "$MOUNT_SCRIPT" <<EOF
#!/bin/zsh
set -euo pipefail
IMG="$IMG"
MNT="$AERIALS"
TMP="$TMP"
mkdir -p "\$MNT"
if ! /sbin/mount | /usr/bin/grep -F " on \$MNT " >/dev/null; then
  if [[ -e "\$IMG" ]]; then
    /usr/bin/hdiutil attach "\$IMG" -mountpoint "\$MNT" -owners on -nobrowse >/dev/null
  else
    exit 0
  fi
fi
mkdir -p "\$MNT/videos" "\$MNT/thumbnails" "\$MNT/.tmp"
chmod 700 "\$MNT/.tmp"
if [[ ! -L "\$TMP" ]]; then
  if [[ -e "\$TMP" ]]; then
    mv "\$TMP" "\$TMP.localbak.\$(date +%Y%m%d-%H%M%S)"
  fi
  ln -s "\$MNT/.tmp" "\$TMP"
fi
EOF
chmod 755 "$MOUNT_SCRIPT"

cat > "$LAUNCH_AGENT" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
  <dict>
    <key>Label</key>
    <string>local.wallpaper-aerials-mount</string>
    <key>ProgramArguments</key>
    <array>
      <string>$MOUNT_SCRIPT</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>StartInterval</key>
    <integer>30</integer>
    <key>StandardOutPath</key>
    <string>/tmp/wallpaper-aerials-mount.log</string>
    <key>StandardErrorPath</key>
    <string>/tmp/wallpaper-aerials-mount.err</string>
  </dict>
</plist>
EOF

launchctl bootout "gui/$(id -u)" "$LAUNCH_AGENT" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$LAUNCH_AGENT" 2>/dev/null || true
launchctl kickstart -k "gui/$(id -u)/local.wallpaper-aerials-mount" 2>/dev/null || true

echo "Verifying same-filesystem rename..."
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

mount | grep -F " on $AERIALS " || true
df -h "$AERIALS"
ls -ld "$TMP"
echo "Done. Now test a new Aerial wallpaper download in System Settings."
