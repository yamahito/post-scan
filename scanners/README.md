# Scanner profiles

One file per scanner model, holding the settings that differ between models.
`setup.sh` picks the profile whose name matches the model reported by
`scanimage -L` (lower case, spaces as hyphens, e.g. `ScanSnap S510M` →
`scansnap-s510m.conf`). For a model with no profile, setup works the settings
out by asking the driver and asking you to press the scan button, writes a new
profile, and offers you a link to send it back to this repository.

| Setting | Meaning |
|---|---|
| `SCANNER_MODEL` | Model name exactly as `scanimage -L` reports it |
| `SCAN_SOURCE` | Feeder source; ideally the duplex (both sides) one |
| `SCAN_MODE` | Colour mode name the driver uses, usually `Color` |
| `SCAN_BUTTON` | Name of the driver's sensor for the button that starts a scan |
| `SCAN_EXTRA_OPTS` | Any further `scanimage` options this model needs |
| `PAGE_WIDTH_MM`, `PAGE_HEIGHT_MM` | Page size to scan (A4 by default) |

Lines starting `#` are notes for people: what was tested, and any quirks.
