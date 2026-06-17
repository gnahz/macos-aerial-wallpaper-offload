#!/bin/zsh
set -euo pipefail

AERIALS="${AERIALS:-$HOME/Library/Application Support/com.apple.wallpaper/aerials}"
TMP="${TMP:-$HOME/Library/Containers/com.apple.wallpaper.extension.aerials/Data/tmp}"
TMP_TARGET="${TMP_TARGET:-$AERIALS/.tmp}"
WAIT_SECONDS="${WAIT_SECONDS:-30}"
STABILIZE_SECONDS="${STABILIZE_SECONDS:-3}"
UID_NUM="$(id -u)"
TS="$(date +%Y%m%d-%H%M%S)"

log() { print -r -- "[$(date '+%Y-%m-%d %H:%M:%S')] $*"; }

recent_integrity_failure() {
  local elapsed window out
  elapsed=$(( $(date +%s) - START_EPOCH + 5 ))
  if (( elapsed < 10 )); then
    window=10
  elif (( elapsed > 120 )); then
    window=120
  else
    window=$elapsed
  fi
  out="$(/usr/bin/log show --last "${window}s" --style compact \
    --predicate '(process CONTAINS[c] "Wallpaper" OR process CONTAINS[c] "ReportCrash" OR eventMessage CONTAINS[c] "aerial" OR eventMessage CONTAINS[c] "wallpaper") && (eventMessage CONTAINS[c] "failed integrity" OR eventMessage CONTAINS[c] "NSCocoaErrorDomain (4099)" OR eventMessage CONTAINS[c] "Too many corpses" OR eventMessage CONTAINS[c] "Trace/BPT")' 2>/dev/null || true)"
  [[ -n "$out" && "$out" != "Timestamp"* ]] && { print -r -- "$out"; return 0; }
  return 1
}

log "Preparing Aerial offload mount paths"
mkdir -p "$AERIALS/videos" "$AERIALS/thumbnails" "$TMP_TARGET" "$(dirname "$TMP")"
chmod 700 "$TMP_TARGET"

log "Phase 1/3: make Data/tmp a real local directory for WallpaperAerialsExtension sandbox integrity startup"
if [[ -L "$TMP" ]]; then
  log "Removing temporary symlink before reload: $TMP -> $(readlink "$TMP")"
  rm "$TMP"
elif [[ -e "$TMP" && ! -d "$TMP" ]]; then
  log "Backing up non-directory tmp path: $TMP.localbak.$TS.notdir"
  mv "$TMP" "$TMP.localbak.$TS.notdir"
fi
mkdir -p "$TMP"
chmod 700 "$TMP"

START_EPOCH="$(date +%s)"
log "Phase 2/3: reload WallpaperAerialsExtension/WallpaperAgent while tmp is real"
/usr/bin/killall WallpaperAerialsExtension WallpaperAgent WallpaperVideoExtension WallpaperImageExtension WallpaperLegacyExtension Wallpaper idleassetsd wallpaperexportd 2>/dev/null || true
/bin/launchctl kickstart -k "gui/$UID_NUM/com.apple.wallpaper.agent" 2>/dev/null || true

extension_running=0
i=0
while (( i < WAIT_SECONDS )); do
  if /usr/bin/pgrep -f '/WallpaperAerialsExtension' >/dev/null 2>&1; then
    extension_running=1
    break
  fi
  sleep 1
  i=$((i + 1))
done

if (( extension_running == 0 )); then
  log "WallpaperAerialsExtension did not start within ${WAIT_SECONDS}s; leaving Data/tmp as a real directory and NOT restoring the symlink."
  exit 3
fi

log "WallpaperAerialsExtension is running; waiting ${STABILIZE_SECONDS}s for sandbox integrity failures"
sleep "$STABILIZE_SECONDS"
if recent_integrity_failure >/tmp/wallpaper-aerials-integrity-failure.$$; then
  log "Integrity failure detected after reload; leaving Data/tmp as a real directory. Details:"
  cat /tmp/wallpaper-aerials-integrity-failure.$$
  rm -f /tmp/wallpaper-aerials-integrity-failure.$$
  exit 4
fi
rm -f /tmp/wallpaper-aerials-integrity-failure.$$
log "Integrity check window is clean"

log "Phase 3/3: restore Data/tmp symlink to the APFS sparsebundle tmp directory"
if [[ -L "$TMP" ]]; then
  current="$(readlink "$TMP")"
  if [[ "$current" != "$TMP_TARGET" ]]; then
    log "Replacing existing tmp symlink: $TMP -> $current"
    rm "$TMP"
    ln -s "$TMP_TARGET" "$TMP"
  fi
elif [[ -d "$TMP" ]]; then
  if [[ -z "$(/bin/ls -A "$TMP" 2>/dev/null || true)" ]]; then
    rmdir "$TMP"
  else
    backup="$TMP.localbak.$TS.after-integrity"
    log "Preserving non-empty local tmp directory as: $backup"
    mv "$TMP" "$backup"
  fi
  ln -s "$TMP_TARGET" "$TMP"
elif [[ -e "$TMP" ]]; then
  backup="$TMP.localbak.$TS.after-integrity"
  log "Preserving existing tmp path as: $backup"
  mv "$TMP" "$backup"
  ln -s "$TMP_TARGET" "$TMP"
else
  ln -s "$TMP_TARGET" "$TMP"
fi

log "Verifying same-filesystem rename after symlink restore"
python3 - <<'PY'
import os, tempfile, sys
from pathlib import Path
srcdir = Path.home() / "Library/Containers/com.apple.wallpaper.extension.aerials/Data/tmp"
dstdir = Path.home() / "Library/Application Support/com.apple.wallpaper/aerials/videos"
s = os.stat(srcdir).st_dev
d = os.stat(dstdir).st_dev
print("same st_dev:", s == d, f"({s} vs {d})")
if s != d:
    sys.exit(5)
fd, src = tempfile.mkstemp(dir=srcdir, prefix=".rename-test-reload-", suffix=".tmp")
os.close(fd)
dst = dstdir / ".rename-test-reload-final"
try:
    os.rename(src, dst)
    print("rename tmp -> videos after reload-safe symlink restore: OK")
finally:
    if os.path.exists(src):
        os.unlink(src)
    if dst.exists():
        dst.unlink()
PY

log "Reload-safe Aerial tmp symlink process complete"
/bin/ls -ld "$TMP"
