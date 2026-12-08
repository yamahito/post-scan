#!/usr/bin/env python3
"""Work out how to drive a scanner, and write a scanner profile for it.

Asks the SANE driver what the scanner can do (scanimage -A), picks the
duplex feeder source and colour mode, then asks you to press the scanner's
button and watches which sensor changes. Prints what it found and writes a
profile in the format of scanners/*.conf.

scanbd must be stopped first: it holds the scanner while it runs.

Usage: post-scan-discover.py [--device DEV] [--no-button-test] [--out FILE]
"""
import argparse
import re
import subprocess
import sys
import time
from datetime import date

# Sensors that change with paper or covers, not buttons
NOT_BUTTONS = {
    "top-edge", "a3-paper", "b4-paper", "a4-paper", "b5-paper", "page-loaded",
    "omr-df", "cover-open", "power-save", "manual-feed", "double-feed",
    "hopper", "adf-open", "card-loaded", "endorser",
}
FLAGS = {"hardware", "inactive", "advanced", "read-only", "software"}


def run(*args, timeout=60):
    return subprocess.run(args, capture_output=True, text=True, timeout=timeout)


def list_devices():
    """[(device, description)] from scanimage -L."""
    out = run("scanimage", "-L").stdout
    return re.findall(r"device `([^']+)' is a (.+)", out)


def model_of(device):
    """'fujitsu:ScanSnap S510M:1492' -> 'ScanSnap S510M'."""
    parts = device.split(":")
    return parts[1] if len(parts) >= 3 else device


def slug(model):
    return re.sub(r"[^a-z0-9]+", "-", model.lower()).strip("-")


def options(device):
    """Parse scanimage -A into {name: {...}}."""
    out = run("scanimage", "-d", device, "-A").stdout
    opts, group = {}, ""
    for line in out.splitlines():
        if m := re.match(r"^  (\S.*):$", line):
            group = m.group(1)
            continue
        m = re.match(r"^    -{1,2}([\w-]+)(.*)$", line)
        if not m:
            continue
        name, rest = m.groups()
        boolean = rest.startswith("[=(yes|no)]")
        if boolean:
            rest = rest[len("[=(yes|no)]"):]
        brackets = re.findall(r"\[([^\]]*)\]", rest)
        flags = {b for b in brackets if b in FLAGS}
        values = [b for b in brackets if b not in FLAGS]
        spec = rest.split(" [", 1)[0].strip()
        opts[name] = {
            "group": group,
            "bool": boolean,
            "spec": spec,
            "choices": spec.split("|") if "|" in spec else [],
            "current": values[0] if values else None,
            "flags": flags,
        }
    return opts


def bool_sensors(opts):
    return {n: o["current"] for n, o in opts.items()
            if o["bool"] and "hardware" in o["flags"] and "inactive" not in o["flags"]}


def choose_source(opts):
    choices = opts.get("source", {}).get("choices", [])
    for c in choices:
        if "duplex" in c.lower():
            return c, True
    for c in choices:
        if "adf" in c.lower() or "front" in c.lower():
            return c, False
    return (choices[0] if choices else ""), False


def choose_mode(opts):
    choices = opts.get("mode", {}).get("choices", [])
    for want in ("Color", "Colour", "24bit Color"):
        if want in choices:
            return want
    for c in choices:
        if "col" in c.lower():
            return c
    return choices[0] if choices else "Color"


def button_test(device, seconds):
    """Return the sensors that went no -> yes while the user pressed buttons."""
    # Some drivers latch a button press until it's read: read twice so an
    # earlier press doesn't hide this one.
    options(device)
    before = bool_sensors(options(device))
    candidates = [n for n in before if n not in NOT_BUTTONS]
    if not candidates:
        return [], []
    print(f"\nPress the button you want to use to start a scan, once, now. "
          f"Watching for {seconds} seconds...", flush=True)
    pressed, deadline = [], time.time() + seconds
    while time.time() < deadline and not pressed:
        now = bool_sensors(options(device))
        pressed = [n for n in candidates if before.get(n) == "no" and now.get(n) == "yes"]
        time.sleep(0.5)
    return pressed, candidates


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--device")
    ap.add_argument("--no-button-test", action="store_true")
    ap.add_argument("--seconds", type=int, default=30)
    ap.add_argument("--out")
    a = ap.parse_args()

    device = a.device
    if not device:
        devices = list_devices()
        if not devices:
            print("No scanner found by SANE (scanimage -L). See docs/ASSISTANT.md, "
                  "'The scanner isn't found'.")
            return 2
        device = devices[0][0]
        if len(devices) > 1:
            print("Several scanners found; using the first: " + device)
    model = model_of(device)
    print(f"Scanner: {model}  (device {device})")

    opts = options(device)
    if not opts:
        print("The driver returned no options; is scanbd still running?")
        return 2

    source, duplex = choose_source(opts)
    mode = choose_mode(opts)
    print(f"Feeder source: {source or '(none listed)'}"
          + ("" if duplex else "  (no duplex source: only one side will be scanned)"))
    print(f"Colour mode:   {mode}")

    # df-action only says what to do on a double feed; the others detect one
    df = [n for n, o in opts.items()
          if n.startswith("df-") and n != "df-action" and "inactive" not in o["flags"]]
    if df:
        print("Double-feed options available: " + ", ".join(df))

    button, note = "", ""
    if a.no_button_test:
        note = "button not tested"
    else:
        pressed, candidates = button_test(device, a.seconds)
        if pressed:
            button = pressed[0]
            print(f"Button found: '{button}'")
        elif candidates:
            note = "no button press detected; candidates: " + ", ".join(candidates)
            print("No button press detected. Possible button sensors: "
                  + ", ".join(candidates))
        else:
            note = "the driver exposes no button sensors"
            print("This driver doesn't report any buttons, so the scan button can't "
                  "start scans. See docs/ASSISTANT.md for alternatives.")
    if not button and "scan" in opts:
        button = "scan"

    profile = "\n".join([
        f"# {model}",
        f"# Discovered by post-scan-discover.py on {date.today().isoformat()}.",
        f"# Driver: SANE \"{device.split(':')[0]}\" backend.",
        *([f"# Double-feed options available (not enabled): {', '.join(df)}"] if df else []),
        *([f"# Note: {note}"] if note else []),
        *([] if duplex else ["# No duplex source: only one side is scanned."]),
        f"SCANNER_MODEL='{model}'",
        f"SCAN_SOURCE='{source}'",
        f"SCAN_MODE='{mode}'",
        f"SCAN_BUTTON='{button}'",
        "SCAN_EXTRA_OPTS=''",
        "PAGE_WIDTH_MM=210",
        "PAGE_HEIGHT_MM=297",
        "",
    ])
    if a.out:
        with open(a.out, "w") as f:
            f.write(profile)
        print(f"Profile written to {a.out}")
    else:
        print("\n" + profile)
    return 0 if button else 1


if __name__ == "__main__":
    sys.exit(main())
