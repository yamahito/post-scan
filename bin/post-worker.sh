#!/bin/bash
# Process every scanned batch waiting in the inbox, oldest first, one at a
# time (a Pi 1 can't afford two OCR jobs at once).
#
# Started by post-worker.path when something arrives in the inbox, and by
# post-worker.timer as a periodic backstop. Each batch moves
#   inbox/ -> work/ -> done/   (or failed/)
# and can be resumed: a batch with a PDF but no TIFFs skips page
# processing, and one marked .ocr-done skips OCR.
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

  tiffs=("$work"/page-*.tif)
  pdfs=("$work"/post-*.pdf)
  if (( ${#tiffs[@]} )); then
    echo "$name: processing pages"
    /usr/local/bin/post-process.py "$work" --delete-tiffs
    rc=$?
    if (( rc == 2 )); then
      echo "$name: every page blank, discarding"
      rm -rf "$work"
      continue
    elif (( rc != 0 )); then
      echo "$name: page processing failed (exit $rc), moved to failed/"
      mv "$work" "$BASE/failed/"
      continue
    fi
    pdfs=("$work"/post-*.pdf)
  elif (( ${#pdfs[@]} )); then
    echo "$name: resuming from existing PDF"
  else
    echo "$name: no pages and no PDF, moved to failed/"
    mv "$work" "$BASE/failed/"
    continue
  fi
  pdf=${pdfs[0]}

  if [[ -e $work/.ocr-done ]]; then
    echo "$name: OCR already done"
  else
    echo "$name: running OCR"
    if ocrmypdf --rotate-pages --rotate-pages-threshold "${ROTATE_THRESHOLD:-8}" \
         -l "${OCR_LANG:-eng}" -j 1 --output-type pdf --optimize 0 \
         --sidecar "$work/text.txt" "$pdf" "$work/ocr.pdf"; then
      mv "$work/ocr.pdf" "$pdf"
      touch "$work/.ocr-done"
    else
      # OCR is a nice-to-have: carry on with the plain PDF rather than stall.
      echo "$name: OCR failed, keeping the PDF without a text layer"
      rm -f "$work/ocr.pdf"
    fi
  fi

  # Step 4 (summarise, name, addressee) and step 5 (email) will go here.

  mv "$work" "$BASE/done/"
  echo "$name: done"
done
