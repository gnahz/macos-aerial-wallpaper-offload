#!/bin/zsh
set -euo pipefail

EXTERNAL_VOLUME="${EXTERNAL_VOLUME:-}"
IMAGE_NAME="${IMAGE_NAME:-WallpaperAerials-APFS}"
BASE="$HOME/Library/Application Support/com.apple.wallpaper"
AERIALS="$BASE/aerials"
TMP="$HOME/Library/Containers/com.apple.wallpaper.extension.aerials/Data/tmp"
LAUNCH_AGENT="$HOME/Library/LaunchAgents/local.wallpaper-aerials-mount.plist"
MOUNT_SCRIPT="$HOME/bin/mount-wallpaper-aerials.sh"

if [[ -z "$EXTERNAL_VOLUME" ]]; then
  echo "Set EXTERNAL_VOLUME, e.g.: EXTERNAL_VOLUME=\"/Volumes/My External Drive\" $0" >&2
  exit 2
fi
BACKUP_ROOT="$EXTERNAL_VOLUME/WallpaperAerials-backups"
IMG="$EXTERNAL_VOLUME/${IMAGE_NAME}.sparsebundle"

osascript -e 'quit app "System Settings"' 2>/dev/null || true
killall WallpaperAerialsExtension WallpaperAgent WallpaperVideoExtension idleassetsd 2>/dev/null || true

launchctl bootout "gui/$(id -u)" "$LAUNCH_AGENT" 2>/dev/null || true
rm -f "$LAUNCH_AGENT" "$MOUNT_SCRIPT"

if [[ -L "$TMP" ]]; then
  rm "$TMP"
fi
TMP_BACKUP="$(ls -td "$TMP.localbak."* 2>/dev/null | head -1 || true)"
if [[ -n "$TMP_BACKUP" ]]; then
  echo "Restoring tmp backup: $TMP_BACKUP"
  mv "$TMP_BACKUP" "$TMP"
else
  echo "Recreating tmp folder: $TMP"
  mkdir -p "$TMP"
  chmod 700 "$TMP"
fi

if /sbin/mount | /usr/bin/grep -F " on $AERIALS " >/dev/null; then
  echo "Detaching mount at: $AERIALS"
  hdiutil detach "$AERIALS" >/dev/null || hdiutil detach "$AERIALS" -force >/dev/null
fi

BACKUP="$(ls -td "$BACKUP_ROOT"/aerials.localbak.* 2>/dev/null | head -1 || true)"
if [[ -z "$BACKUP" ]]; then
  echo "No aerials.localbak backup found under: $BACKUP_ROOT" >&2
  echo "Leaving current AERIALS path as-is: $AERIALS" >&2
  exit 1
fi

if [[ -e "$AERIALS" ]]; then
  if [[ -d "$AERIALS" ]] && [[ -z "$(ls -A "$AERIALS" 2>/dev/null || true)" ]]; then
    rmdir "$AERIALS"
  else
    mv "$AERIALS" "$AERIALS.rollback-leftover.$(date +%Y%m%d-%H%M%S)"
  fi
fi

echo "Restoring Aerials backup: $BACKUP -> $AERIALS"
mv "$BACKUP" "$AERIALS"

if [[ -e "$IMG" ]]; then
  echo "Sparsebundle preserved at: $IMG"
  echo "Delete it manually after verifying rollback if desired."
fi

ls -ld "$AERIALS"
du -sh "$AERIALS" 2>/dev/null || true
ls -ld "$TMP"
echo "Rollback complete."
