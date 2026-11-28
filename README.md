# post-scan

Turn paper post into searchable PDFs at the press of a button, using an old
document scanner and a Raspberry Pi, even a first-generation one.

Put a letter in the scanner and press its button. A few minutes later it has
been turned into a compact, searchable PDF with blank pages removed and
sideways pages turned upright. Later stages will summarise it, name it and
email it to you.

## Hardware it was built on

- Fujitsu ScanSnap S510M (any SANE-supported scanner with a sheet feeder and a
  scan button exposed as a sensor should work)
- Raspberry Pi Model B (2011), Raspberry Pi OS Bookworm, Wi-Fi dongle

A Pi 1 does all of this, but OCR takes about four minutes a page. That's why
everything slow happens in a background queue.

## How it works

```
scan button ─► scanbd ─► post-scan.sh ─► scanning/<time>/page-NN.tif   (~10 s)
                                     └─► moved into inbox/<time>/
inbox/ changes ─► post-worker.path ─► post-worker.sh, one batch at a time:
    inbox/ ─► work/
      post-process.py : drop blank pages, colour or grey per page, JPEG, one PDF
      ocrmypdf        : rotate sideways pages, add a text layer, write text.txt
    work/ ─► done/        (or failed/)
post-worker.timer: every 15 minutes, catches anything missed
```

- **Blank pages** are detected relative to each page's own paper colour,
  so blank backs on grey recycled paper are dropped too.
- **Colour** is kept only on pages with a meaningful amount of it;
  everything else becomes greyscale, about half the size.
- **Interrupted batches are resumed**: a batch with a PDF but no TIFFs skips
  page processing, and one marked `.ocr-done` skips OCR.
- **OCR is best-effort**: if it fails, the batch continues without a text layer
  rather than getting stuck.

## Layout

| Path | Installed to | Purpose |
|---|---|---|
| `scanbd/post-scan.sh` | `/etc/scanbd/scripts/` | Run by the scan button; scans only |
| `bin/post-worker.sh` | `/usr/local/bin/` | Queue worker |
| `bin/post-process.py` | `/usr/local/bin/` | Pages to PDF |
| `systemd/post-worker.*` | `/etc/systemd/system/` | Path watcher, service, backstop timer |
| `config.example` | `/etc/post-scan/config` | Settings (only if no config exists yet) |

## Installing

Prerequisites on the Pi:

```
sudo apt install sane-utils scanbd python3-pil python3-numpy img2pdf ocrmypdf tesseract-ocr-eng
sudo usermod -aG scanner $USER
```

Point scanbd's scan action at the script: in `/etc/scanbd/scanbd.conf`, in
`action scan`, set `script = "post-scan.sh"`. It's also worth making it
trigger on `from-value = 0`, `to-value = 1`.

Then install the latest release (no git needed on the Pi):

```
curl -fsSL https://github.com/OWNER/post-scan/releases/latest/download/post-scan.tar.gz \
  | tar xz -C /tmp && sudo /tmp/post-scan/install.sh
```

Run the same command to update. Your config is never overwritten, and
`cat /usr/local/share/post-scan/VERSION` shows what's installed. Then check
`/etc/post-scan/config`, especially `SCANNER_DEVICE` (see `scanimage -L`).

(Release downloads only work without a login on a public repository. On a
private one you'd need a token and the GitHub API.)

## Releasing

Commits follow [Conventional Commits](https://www.conventionalcommits.org/).
On every push to `main`, release-please updates a release PR with the next
version and changelog. Merging it tags the release, and the workflow attaches
`post-scan.tar.gz`, built with `git archive`.

## Day-to-day

```
journalctl -f -t post-scan -t post-worker   # watch what's happening
ls /srv/post/failed                         # anything that needs attention
mv /srv/post/failed/<batch> /srv/post/inbox/   # retry a failed batch
```

When testing manually with `scanimage`, stop scanbd first
(`sudo systemctl stop scanbd`), because it holds the scanner while running.

## Roadmap

1. ~~Scan from the button~~
2. ~~Blank-page removal, colour or grey per page, JPEG, PDF~~
3. ~~OCR with automatic rotation, in a background queue~~
4. Summarise, name and identify the addressee using an LLM API (Claude Haiku),
   with a timestamp fallback
5. Email the PDF with that summary; email failures too
6. Small status web page: queue, history, retry, resend
