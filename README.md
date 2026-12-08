# post-scan

Turn paper post into searchable PDFs at the press of a button, using an old
document scanner and a Raspberry Pi, even a first-generation one.

Put a letter in the scanner and press its button. A few minutes later it has
been turned into a compact, searchable PDF with blank pages removed and
sideways pages turned upright, then described by Claude: who sent it, who
it's for, what it's about, and whether it can be ignored, needs reading,
needs a reply or needs some other action. The PDF is named after it and
emailed to you with that summary in the message.

## Hardware it was built on

- Fujitsu ScanSnap S510M (any SANE-supported scanner with a sheet feeder and a
  scan button exposed as a sensor should work; see `scanners/`)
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
      post-summarise.py : describe the letter with Claude (summary.json),
                          rename the PDF "<date> <sender> - <title>.pdf"
      post-email.py     : email the PDF, with the summary as the message
    work/ ─► done/        (or failed/; or retry/ if email failed)
post-worker.timer: every 15 minutes, catches anything missed
```

- **Blank pages** are detected relative to each page's own paper colour,
  so blank backs on grey recycled paper are dropped too.
- **Colour** is kept only on pages with a meaningful amount of it;
  everything else becomes greyscale, about half the size.
- **Interrupted batches are resumed**: a batch with a PDF but no TIFFs skips
  page processing, and one marked `.ocr-done` skips OCR.
- **OCR and the summary are best-effort**: if either fails, the batch carries
  on (without a text layer, or with its timestamp name) rather than getting
  stuck. `summary.json` records why a summary is missing.
- **Each batch keeps a `log.txt`**, because the Pi's journal doesn't survive
  a reboot.

### Email

Each letter arrives as one email with the PDF attached. The subject says what
it needs, for example
`[Post] Respond by Tue 1 Dec: Diabetic eye screening final reminder (Sheffield Teaching Hospitals)`,
and the message holds the summary, the to-do list, and who it's for. If the
summary failed, you still get the PDF, with a message saying why.

The Pi has to log in to a mail server to send (sending directly from a home
connection is blocked or binned as spam), so use an account that exists only
for this, such as a separate Gmail account with an app password, never your
own. If sending fails, the batch waits in `retry/` and is tried again every 15
minutes, for up to 12 hours, before going to `failed/`.

### What the summary records

The summary is a cover note: it tells the reader what the letter is and
whether they need to do anything, so they only open the PDF when it matters.
It doesn't comment on OCR quality, makes sensible guesses, and leaves out
reference numbers, your own address and marketing.

`summary.json` holds the sender, the letter's date, a short title, a one- or
two-sentence summary written to the reader, the addressee as written and
which household member that is, up to three actions, a deadline, any
**appointment** (date, time, place; the email subject then reads e.g.
`[Post] Appointment Fri 8 Jan, 9:50am: ...`), any **amount** with what it
means (to pay, paid automatically, in credit...) and how it's paid, and a
**disposition**:

| Disposition | Meaning |
|---|---|
| `ignore` | Nothing to read closely or do: marketing, routine statements, receipts |
| `read` | Worth reading and understanding, but needs no reply or action |
| `respond` | Needs a reply to the sender: form, call, booking, opting out |
| `act` | Needs some other action: pay, attend, renew, cancel, submit a reading |

`POST_NOTES` in the config is plain-English guidance for the summariser about
your household, for example *"Utility bills are paid by Direct Debit: routine
ones can be ignored unless something has changed."*

Only the OCR text is sent to the API, never the page images. A typical letter
uses a couple of thousand tokens: a small fraction of a penny with Claude Haiku.

## Layout

| Path | Installed to | Purpose |
|---|---|---|
| `scanbd/post-scan.sh` | `/etc/scanbd/scripts/` | Run by the scan button; scans only |
| `bin/post-worker.sh` | `/usr/local/bin/` | Queue worker |
| `bin/post-process.py` | `/usr/local/bin/` | Pages to PDF |
| `bin/post-summarise.py` | `/usr/local/bin/` | Summary and naming via the Claude API |
| `bin/post-email.py` | `/usr/local/bin/` | Email delivery |
| `systemd/post-worker.*` | `/etc/systemd/system/` | Path watcher, service, backstop timer |
| `config.example` | `/etc/post-scan/config` | Settings (only if no config exists yet) |

## Installing

> **New to Linux, or setting this up with an AI assistant?** Give your
> assistant this repository's address and ask it to follow
> [docs/ASSISTANT.md](docs/ASSISTANT.md). It covers what to get ready, each
> step, and what to do when something goes wrong.

You need a Debian, Ubuntu or Raspberry Pi OS computer with the scanner
plugged in, and ideally a Claude API key and a separate email account for
sending (see the guide). Then:

```
curl -fsSL https://github.com/yamahito/post-scan/releases/latest/download/post-scan.tar.gz \
  | tar xz -C /tmp && sudo /tmp/post-scan/setup.sh
```

`setup.sh` installs the packages, finds the scanner, works out its settings
(from `scanners/` for known models, or by asking you to press its button),
asks for your settings, connects the button, offers to stop the computer
sleeping, and sends a test email. Run it again at any time; it keeps your
answers as defaults. `cat /usr/local/share/post-scan/VERSION` shows what's
installed.

**Updating:** download the latest release the same way and run
`sudo /tmp/post-scan/install.sh`, which updates the code and leaves your
config alone. After an update, compare `/etc/post-scan/config` with
`config.example` for new settings, or run `setup.sh` again.

### Scanner models

Settings that differ between scanners live in `scanners/<model>.conf` (see
[scanners/README.md](scanners/README.md)). If yours isn't there, `setup.sh`
discovers its settings and gives you a link to contribute the profile back.

### Installing by hand

If you'd rather not use `setup.sh`: install `sane-utils scanbd python3-pil
python3-numpy img2pdf ocrmypdf tesseract-ocr-eng`, add yourself to the
`scanner` group, and in `/etc/scanbd/scanbd.conf`'s `action scan` set
`script = "post-scan.sh"`, `from-value = 0` and `to-value = 1`. Run
`sudo ./install.sh` from the release, then edit `/etc/post-scan/config`.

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
4. ~~Summarise, name and identify the addressee using Claude, with a
   timestamp fallback~~
5. ~~Email the PDF with that summary; email failures too~~
6. Small status web page: queue, history, retry, resend

## Licence

MIT. See [LICENSE](LICENSE).
