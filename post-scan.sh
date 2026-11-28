#!/bin/bash
# Run by scanbd when the ScanSnap's scan button is pressed.
# Only scans; the post-worker service does everything slow, so the
# scanner is free for the next letter within seconds.
set -uo pipefail
umask 002
TS=$(date +%Y%m%d-%H%M%S)
TMP="/srv/post/scanning/$TS"
mkdir -p "$TMP"
logger -t post-scan "button on ${SCANBD_DEVICE:-unknown}, scanning to $TMP"
scanimage -d "$SCANBD_DEVICE" --source "ADF Duplex" --mode Color --resolution 200 \
  --page-width 210 --page-height 297 -x 210 -y 297 \
  --format=tiff --batch="$TMP/page-%02d.tif"
rc=$?
n=$(find "$TMP" -name 'page-*.tif' | wc -l)
logger -t post-scan "finished: $n page(s), scanimage exit $rc"
if (( n > 0 )); then
  # Moving the finished folder into the inbox is what wakes the worker.
  # Naming the target in full means this fails, rather than renaming the
  # folder to "inbox", if the inbox is ever missing.
  mv "$TMP" "/srv/post/inbox/$TS"
else
  rmdir "$TMP"
fi
