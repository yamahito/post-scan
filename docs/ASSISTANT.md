# Guide for an AI assistant helping someone install post-scan

You're helping someone set up **post-scan**: a document scanner plus a Linux
computer that turns paper post into searchable PDFs at the press of the
scanner's button, has Claude summarise each letter (who it's from, who it's
for, whether it can be ignored, needs reading, needs a reply or needs action)
and emails it to them.

Assume the person may be new to Linux and the command line unless they say
otherwise. Work one step at a time.

## How to help

- **One command at a time.** Explain in a sentence what it does, ask them to
  run it in a Terminal, and ask for the output before going on.
- **Never ask them to paste secrets into the chat.** The API key and the email
  app password are typed only into `setup.sh`'s prompts, which hide them.
  If they paste one anyway, suggest replacing it, without making a fuss.
- **Commands with `sudo` ask for their own login password.** Nothing appears
  while they type it; that's normal.
- Read `README.md` for how the pipeline works if you need more depth.

## Before starting: what they need ready

1. **The computer**: Debian, Ubuntu or Raspberry Pi OS, connected to the
   internet, which can stay switched on near the scanner.
2. **The scanner**: plugged into that computer by USB and switched on.
3. **A Claude API key** (optional but recommended): sign up at
   https://platform.claude.com, add about $5 of credit (it lasts years at a
   few hundredths of a penny per letter), and create a key, ideally under a
   service account with the lowest role, expiring in a year.
   This is separate from a claude.ai subscription.
4. **A sending email account used only for this**, e.g. a new Gmail account
   such as `ourhouse.post@gmail.com`, with 2-Step Verification turned on and
   an **app password** created at https://myaccount.google.com/apppasswords.
   Don't use their main account: the password is stored on the computer.
5. **Where letters should go**, e.g. `them+scanned@gmail.com` (Gmail ignores
   everything after `+`, which makes filtering easy).
6. **How post addresses each person in the house** (e.g. "Mr A Brady").

## Installing

```
curl -fsSL https://github.com/yamahito/post-scan/releases/latest/download/post-scan.tar.gz | tar xz -C /tmp
sudo /tmp/post-scan/setup.sh
```

`setup.sh` goes through seven numbered steps and explains each one. It asks
questions in step 4 and, for a scanner model it doesn't know, asks them to
press the scanner's button in step 3. Running it again is safe: it keeps
previous answers as defaults.

To **update** later, run the same two commands again.

## Checking it works

- Step 7 sends a **test email**. If it doesn't arrive, check spam. New
  sending accounts often land there. In their own Gmail, create a filter
  for `to:them+scanned@gmail.com` with *Never send it to Spam* and a label.
- Then put a letter in and press the button. Watch progress with
  `journalctl -f -t post-scan -t post-worker`. On a normal PC a letter
  arrives in about a minute; on a Raspberry Pi 1, several minutes per page.
- Each letter's folder is kept in `/srv/post/done/<date-time>/` with the PDF,
  `summary.json` (the summary), `text.txt` (OCR text) and `log.txt`.

## Troubleshooting

| Symptom | Likely cause and fix |
|---|---|
| **The scanner isn't found** (step 2) | Check USB and power, and that the scanner is "on" (many ScanSnaps only power up with their lid or tray open). If `sane-find-scanner` lists it but `scanimage -L` doesn't, the model may need firmware: some Fujitsu ScanSnaps (S1100, S1300, S1500 and others) use SANE's `epjitsu` driver, which needs a `.nal` firmware file copied from Fujitsu's Windows or Mac software into `/usr/share/sane/epjitsu/`. See `man sane-epjitsu`. If the model isn't supported by SANE at all, post-scan can't drive it. |
| **No button found** during the button test | The driver may report the button under another name. Run setup again and press each button once. If the driver reports no buttons, the button can't trigger scans. Open an issue on GitHub. |
| **Pressing the button does nothing** | Is the scanner service running? `systemctl status scanbd`. Was the computer asleep? (Setup offers to switch sleep off.) Check `journalctl -u scanbd` for the button being seen. |
| **"Device busy" when testing by hand** | `scanbd` holds the scanner while it runs. Stop it first (`sudo systemctl stop scanbd`), start it again afterwards. The desktop's Document Scanner app can't use the scanner while `scanbd` runs, either. |
| **Email says "no summary"** | The reason is in the email. Usually: no API key, no credit left, or an expired key. Re-run setup to change the key. |
| **"Email failed"** in the log | Wrong app password or account; the letter waits in `/srv/post/retry/` and is retried every 15 minutes. Fix with setup, then it goes out on its own. |
| **Two sheets scanned as one** | A double feed, usually a worn separation pad and pick roller on an older scanner. Replacement parts are cheap; search for the model's pad part number. Fanning folded letters before feeding helps. |
| **Something stuck in `/srv/post/failed/`** | Read its `log.txt`. To retry, move the folder into `/srv/post/inbox/`. |

## A new scanner model

If `setup.sh` had to discover the scanner's settings, it finishes by printing
two links: one proposes the new `scanners/<model>.conf` as a pull request (it
needs a GitHub account; GitHub makes a personal copy of the project if
needed), the other opens an issue with the same settings. Encourage them to
use one once scanning works, so the next person with that scanner gets a
known-good profile.
