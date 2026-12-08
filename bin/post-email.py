#!/usr/bin/env python3
"""Email a processed letter: the PDF attached, the summary in the message.

Uses summary.json when it has a summary; otherwise sends a plain "scanned
letter" email saying why there's no summary, so nothing is ever held back.

Settings (from /etc/post-scan/config via the environment):
  SMTP_HOST, SMTP_PORT   e.g. smtp.gmail.com, 465 (SSL) or 587 (STARTTLS)
  SMTP_USER, SMTP_PASSWORD
  MAIL_FROM              default: SMTP_USER
  MAIL_TO                where the post goes, e.g. you+scanned@gmail.com

Exit status: 0 sent, 1 failed (worth retrying), 3 email not configured.

Usage: post-email.py DIR
       post-email.py --test     send a short test message
"""
import json
import os
import smtplib
import socket
import ssl
import sys
from datetime import date, datetime
from email.message import EmailMessage
from email.utils import formatdate, make_msgid
from pathlib import Path

LABELS = {
    "ignore": "Can be ignored",
    "read": "Read",
    "respond": "Respond",
    "act": "Action needed",
}


def nice_date(iso, with_day=True):
    try:
        d = date.fromisoformat(iso)
    except (TypeError, ValueError):
        return None
    return d.strftime("%a %-d %b %Y" if with_day else "%-d %b %Y")


def nice_time(hhmm):
    """'09:50' -> '9:50am'; None or rubbish -> None."""
    try:
        h, m = (int(x) for x in hhmm.split(":"))
    except (AttributeError, ValueError):
        return None
    suffix = "am" if h < 12 else "pm"
    h = h % 12 or 12
    return f"{h}:{m:02d}{suffix}" if m else f"{h}{suffix}"


def scanned_at(folder):
    try:
        return datetime.strptime(folder.name, "%Y%m%d-%H%M%S").strftime("%a %-d %b %Y, %H:%M")
    except ValueError:
        return folder.name


def compose(folder, pdf):
    try:
        s = json.loads((folder / "summary.json").read_text())
    except (OSError, ValueError):
        s = {"ok": False, "error": "no summary.json"}
    ocr = (folder / ".ocr-done").exists()
    when = scanned_at(folder)

    if not s.get("ok"):
        subject = f"[Post] Scanned letter, {when} (no summary)"
        body = [
            f"A letter was scanned on {when}, but it couldn't be summarised:",
            f"  {s.get('error', 'unknown reason')}",
            "",
            "The PDF is attached." + ("" if ocr else " OCR also failed, so it isn't searchable."),
        ]
        return subject, "\n".join(body)

    disp = s.get("disposition", "read")
    label = LABELS.get(disp, disp.title())
    event = s.get("event") or {}
    if s.get("deadline") and s.get("deadline") == event.get("date"):
        s["deadline"] = None           # an appointment's date isn't a deadline
    deadline = nice_date(s.get("deadline"))
    short_deadline = deadline.rsplit(" ", 1)[0] if deadline else None   # drop the year
    event_day = nice_date(event.get("date"))
    event_time = nice_time(event.get("time"))
    amount = s.get("amount")
    meaning = s.get("amount_meaning")
    if short_deadline and disp in ("respond", "act"):
        tag = f"{label} by {short_deadline}"
    elif event_day:
        tag = "Appointment " + event_day.rsplit(" ", 1)[0] + (f", {event_time}" if event_time else "")
    else:
        tag = label
    subject = f"[Post] {tag}: {s.get('title', 'Letter')} ({s.get('sender', 'unknown sender')})"

    body = [s.get("summary", "").strip(), ""]
    actions = [a for a in s.get("actions") or [] if a.strip()]
    if actions:
        body += ["To do:"] + [f"  - {a}" for a in actions] + [""]
    if event_day:
        body.append(f"When:     {event_day}" + (f", {event_time}" if event_time else ""))
        if event.get("place"):
            body.append(f"Where:    {event['place']}")
    if amount:
        body.append(f"Amount:   {amount}" + (f" ({meaning})" if meaning else "")
                    + (f", {s['payment']}" if s.get("payment") else ""))
    if event_day or amount:
        body.append("")
    who = s.get("household_member", "unknown")
    addressee = s.get("addressee")
    body += [
        f"For:      {who}" + (f" ({addressee})" if addressee else ""),
        f"From:     {s.get('sender', 'unknown')}",
        f"Dated:    {nice_date(s.get('letter_date'), False) or 'not stated'}",
        f"Needs:    {label}" + (f", by {deadline}" if deadline else ""),
        f"Scanned:  {when}",
    ]
    if not ocr:
        body.append("(OCR failed, so the PDF isn't searchable.)")
    return subject, "\n".join(body)


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    test = sys.argv[1] == "--test"
    folder = Path(sys.argv[1])
    env = os.environ.get
    host, to = env("SMTP_HOST", "").strip(), env("MAIL_TO", "").strip()
    if not host or not to:
        print("email not configured (SMTP_HOST / MAIL_TO)")
        return 3
    port = int(env("SMTP_PORT", "465"))
    user, password = env("SMTP_USER", ""), env("SMTP_PASSWORD", "")
    sender = env("MAIL_FROM", "") or user

    pdf = None
    if test:
        subject = "[Post] Test message from the post scanner"
        body = (f"This is a test from post-scan on {socket.gethostname()}.\n"
                "If you can read it, scanned letters will arrive here too.")
    else:
        pdfs = sorted(folder.glob("*.pdf"))
        if not pdfs:
            print("no PDF to send")
            return 1
        pdf = pdfs[0]
        subject, body = compose(folder, pdf)

    msg = EmailMessage()
    msg["Subject"] = subject
    msg["From"] = sender
    msg["To"] = to
    msg["Date"] = formatdate(localtime=True)
    msg["Message-ID"] = make_msgid(domain=socket.gethostname())
    if pdf:
        msg["X-Post-Scan-Batch"] = folder.name
        msg.set_content(body + f"\n\nAttached: {pdf.name}\n")
        msg.add_attachment(pdf.read_bytes(), maintype="application", subtype="pdf",
                           filename=pdf.name)
    else:
        msg.set_content(body + "\n")

    try:
        ctx = ssl.create_default_context()
        if port == 465:
            server = smtplib.SMTP_SSL(host, port, timeout=60, context=ctx)
        else:
            server = smtplib.SMTP(host, port, timeout=60)
            server.starttls(context=ctx)
        with server:
            if user:
                server.login(user, password)
            server.send_message(msg)
    except Exception as e:  # report and let the worker retry later
        print(f"email failed: {type(e).__name__}: {e}")
        return 1
    print(f"emailed to {to}: {subject}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
