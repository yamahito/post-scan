#!/bin/bash
# Process every scanned batch waiting in /srv/post/inbox, oldest first,
# one at a time (a Pi 1 can't afford two OCR jobs at once).
set -uo pipefail
umask 002
shopt -s nullglob
set -a; [[ -r /etc/post-scan/config ]] && . /etc/post-scan/config; set +a
BASE=${POST_BASE:-/srv/post}

# A batch left in work/ means a previous run was interrupted: retry it.
for d in "$BASE"/work/*/; do
  echo "$(basename "$d"): interrupted earlier, re-queueing"
  mv "${d%/}" "$BASE/inbox/"
done

while :; do
  # Anything in the inbox that isn't a scan folder would make systemd
  # restart this worker in a loop, so move it out of the way.
  for f in "$BASE"/inbox/*; do
    if [[ ! -d $f ]]; then
      echo "$(basename "$f"): not a scan folder, moved to failed/"
      mv "$f" "$BASE/failed/"
    fi
  done
  batches=("$BASE"/inbox/*/)
  (( ${#batches[@]} )) || break
  name=$(basename "${batches[0]}")
  work="$BASE/work/$name"
  if ! mv "$BASE/inbox/$name" "$work"; then
    echo "$name: could not move into work/, stopping"
    exit 1
  fi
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
  pdf=${pdfs[0]}
  echo "$name: running OCR"
  if ocrmypdf --rotate-pages --rotate-pages-threshold 8 -l eng -j 1 \
       --output-type pdf --optimize 0 --sidecar "$work/text.txt" \
       "$pdf" "$work/ocr.pdf"; then
    mv "$work/ocr.pdf" "$pdf"
  else
    # OCR is a nice-to-have: carry on with the plain PDF rather than stall.
    echo "$name: OCR failed, keeping the PDF without a text layer"
    rm -f "$work/ocr.pdf"
  fi

  # Step 4 (summarise and name) and step 5 (email) will go here.

  mv "$work" "$BASE/done/"
  echo "$name: done"
done
