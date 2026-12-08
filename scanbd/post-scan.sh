#!/bin/bash
# Run by scanbd when the scanner's scan button is pressed.
# Only scans; the post-worker service does everything slow, so the
# scanner is free for the next letter within seconds.
set -uo pipefail
umask 002
set -a; [[ -r /etc/post-scan/config ]] && . /etc/post-scan/config; set +a
BASE=${POST_BASE:-/srv/post}
DEVICE=${SCANBD_DEVICE:-$SCANNER_DEVICE}
W=${PAGE_WIDTH_MM:-210} H=${PAGE_HEIGHT_MM:-297}

TS=$(date +%Y%m%d-%H%M%S)
TMP="$BASE/scanning/$TS"
mkdir -p "$TMP"
logger -t post-scan "button on $DEVICE, scanning to $TMP"
# SCAN_EXTRA_OPTS is deliberately unquoted: it holds model-specific options.
# shellcheck disable=SC2086
scanimage -d "$DEVICE" --source "${SCAN_SOURCE:-ADF Duplex}" --mode "${SCAN_MODE:-Color}" \
  --resolution "${SCAN_DPI:-200}" \
  --page-width "$W" --page-height "$H" -x "$W" -y "$H" \
  ${SCAN_EXTRA_OPTS:-} \
  --format=tiff --batch="$TMP/page-%02d.tif"
rc=$?
n=$(find "$TMP" -name 'page-*.tif' | wc -l)
logger -t post-scan "finished: $n page(s), scanimage exit $rc"
if (( n > 0 )); then
  # Moving the finished folder into the inbox is what wakes the worker.
  # The full target path makes this fail, rather than rename the folder
  # to "inbox", if the inbox is ever missing.
  mv "$TMP" "$BASE/inbox/$TS"
else
  rmdir "$TMP"
fi
