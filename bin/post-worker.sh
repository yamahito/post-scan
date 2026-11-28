#!/bin/bash
# Process every scanned batch waiting in the inbox, oldest first, one at a
# time (a Pi 1 can't afford two OCR jobs at once).
#
# Started by post-worker.path when something arrives in the inbox, and by
# post-worker.timer as a periodic backstop. Each batch moves
#   inbox/ -> work/ -> done/   (or failed/, or retry/ if email failed)
# and can be resumed: a batch with a PDF but no TIFFs skips page
# processing, and .ocr-done, .summary-done and .emailed skip those steps.
set -uo pipefail
umask 002
shopt -s nullglob
set -a; [[ -r /etc/post-scan/config ]] && . /etc/post-scan/config; set +a
BASE=${POST_BASE:-/srv/post}

# Batches left in work/ mean a previous run was interrupted: queue them again.
for d in "$BASE"/work/*/; do
  echo "$(basename "$d"): interrupted earlier, re-queueing"
  mv "${d%/}" "$BASE/inbox/" || echo "$(basename "$d"): could not re-queue"
done

# Anything in the inbox that isn't a batch folder is moved aside.
for f in "$BASE"/inbox/*; do
  if [[ ! -d $f ]]; then
    echo "$(basename "$f"): not a scan folder, moved to failed/"
    mv "$f" "$BASE/failed/" || echo "$(basename "$f"): could not move it either"
  fi
done

# Batches whose email failed wait in retry/ until their .retry-after time.
now=$(date +%s)
for d in "$BASE"/retry/*/; do
  due=$(cat "$d.retry-after" 2>/dev/null || echo 0)
  if (( now >= due )); then
    echo "$(basename "$d"): retrying email"
    mv "${d%/}" "$BASE/inbox/" || echo "$(basename "$d"): could not re-queue"
  fi
done

# Log to the journal and to the batch's own log.txt
log() { echo "$name: $*"; echo "$(date '+%F %T') $*" >> "$work/log.txt"; }
# Run a command, copying its output to the journal and log.txt; keep its status
run() { "$@" 2>&1 | tee -a "$work/log.txt"; return "${PIPESTATUS[0]}"; }

declare -A skip=()
while :; do
  name=
  for b in "$BASE"/inbox/*/; do
    b=$(basename "$b")
    [[ -z ${skip[$b]:-} ]] && { name=$b; break; }
  done
  [[ -n $name ]] || break

  work="$BASE/work/$name"
  if ! mv "$BASE/inbox/$name" "$work"; then
    echo "$name: could not move into work/ (permissions?), skipping for now"
    skip[$name]=1
    continue
  fi

  rm -f "$work/ocr.pdf"   # leftover from an interrupted OCR run
  tiffs=("$work"/page-*.tif)
  pdfs=("$work"/*.pdf)
  if (( ${#tiffs[@]} )); then
    log "processing pages"
    run /usr/local/bin/post-process.py "$work" --delete-tiffs
    rc=$?
    if (( rc == 2 )); then
      log "every page blank, discarding"
      rm -rf "$work"
      continue
    elif (( rc != 0 )); then
      log "page processing failed (exit $rc), moved to failed/"
      mv "$work" "$BASE/failed/"
      continue
    fi
    pdfs=("$work"/*.pdf)
  elif (( ${#pdfs[@]} )); then
    log "resuming from existing PDF"
  else
    log "no pages and no PDF, moved to failed/"
    mv "$work" "$BASE/failed/"
    continue
  fi
  pdf=${pdfs[0]}

  if [[ -e $work/.ocr-done ]]; then
    log "OCR already done"
  else
    log "running OCR"
    if run ocrmypdf --rotate-pages --rotate-pages-threshold "${ROTATE_THRESHOLD:-8}" \
         -l "${OCR_LANG:-eng}" -j 1 --output-type pdf --optimize 0 \
         --sidecar "$work/text.txt" "$pdf" "$work/ocr.pdf"; then
      mv "$work/ocr.pdf" "$pdf"
      touch "$work/.ocr-done"
    else
      # OCR is a nice-to-have: carry on with the plain PDF rather than stall.
      log "OCR failed, keeping the PDF without a text layer"
      rm -f "$work/ocr.pdf"
    fi
  fi

  if [[ -e $work/.summary-done ]]; then
    log "summary already done"
  else
    log "summarising"
    # Never blocks the letter: on failure the PDF keeps its timestamp name and
    # summary.json records why, for the email to explain.
    if run /usr/local/bin/post-summarise.py "$work"; then
      touch "$work/.summary-done"
    else
      log "no summary; keeping the timestamp name"
    fi
  fi

  if [[ -e $work/.emailed ]]; then
    log "already emailed"
  else
    log "emailing"
    run /usr/local/bin/post-email.py "$work"
    rc=$?
    if (( rc == 0 )); then
      touch "$work/.emailed"
      rm -f "$work/.retry-after"
    elif (( rc == 3 )); then
      log "email not configured; leaving the letter in done/"
    else
      # Probably the network or the mail server: try again later, but give
      # up eventually so a permanent problem shows up in failed/.
      tries=$(( $(cat "$work/.email-attempts" 2>/dev/null || echo 0) + 1 ))
      echo "$tries" > "$work/.email-attempts"
      if (( tries >= ${EMAIL_MAX_ATTEMPTS:-48} )); then
        log "email failed $tries times, moved to failed/"
        mv "$work" "$BASE/failed/"
        continue
      fi
      wait=${EMAIL_RETRY_MINUTES:-15}
      echo $(( $(date +%s) + wait * 60 )) > "$work/.retry-after"
      log "email failed (attempt $tries), retrying in about $wait minutes"
      mv "$work" "$BASE/retry/"
      continue
    fi
  fi

  log "done"
  mv "$work" "$BASE/done/"
done
