#!/bin/bash
# Guided setup for post-scan on Debian, Ubuntu or Raspberry Pi OS.
#
# Run it from the unpacked release, as an ordinary user with sudo:
#   sudo ./setup.sh
#
# It installs what's needed, finds the scanner and works out its settings
# (using scanners/<model>.conf if this model is known), connects the scan
# button, asks for your API key, email settings and household, installs the
# pipeline and sends a test email. Run it again at any time: it keeps your
# existing answers as defaults.
set -euo pipefail
cd "$(dirname "$0")"
HERE=$PWD
REPO=yamahito/post-scan
CONFIG=/etc/post-scan/config
SCANBD_CONF=/etc/scanbd/scanbd.conf

# --- helpers ------------------------------------------------------------------
bold()  { printf '\n\033[1m%s\033[0m\n' "$*"; }
info()  { printf '  %s\n' "$*"; }
fail()  { printf '\n\033[31mProblem:\033[0m %s\n' "$*" >&2; exit 1; }
# ask "Question" "default" -> answer on stdout (the prompt goes to the terminal)
ask() {
  local reply
  read -r -p "  $1${2:+ [$2]}: " reply </dev/tty
  printf '%s' "${reply:-${2:-}}"
}
# ask_secret "Question" "existing" -> answer; Enter keeps the existing value
ask_secret() {
  local reply hint=""
  [[ -n ${2:-} ]] && hint=" (Enter keeps the current one)"
  read -r -s -p "  $1$hint: " reply </dev/tty
  echo >/dev/tty
  printf '%s' "${reply:-${2:-}}"
}
yesno() {
  local reply
  read -r -p "  $1 [Y/n] " reply </dev/tty
  [[ ${reply:-y} =~ ^[Yy] ]]
}
# current value of KEY in the existing config, if any
current() {
  [[ -r $CONFIG ]] || return 0
  # shellcheck disable=SC1090
  ( set +u; . "$CONFIG" >/dev/null 2>&1; eval "printf '%s' \"\${$1:-}\"" )
}

[[ $EUID -eq 0 ]] || fail "please run this with sudo:  sudo $0"
ME=${SUDO_USER:-root}
command -v apt-get >/dev/null || fail "this setup only knows Debian-style systems (apt)."

# --- 1. software ----------------------------------------------------------------
bold "1/7  Installing the software this needs (a few minutes the first time)"
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
  sane-utils scanbd python3-pil python3-numpy img2pdf ocrmypdf tesseract-ocr-eng curl >/dev/null
if [[ $ME != root ]]; then usermod -aG scanner "$ME"; fi
info "Done."

# --- 2. find the scanner ----------------------------------------------------------
bold "2/7  Looking for the scanner"
info "Make sure it's plugged in, switched on and has its paper tray or lid open."
systemctl stop scanbd 2>/dev/null || true      # scanbd holds the scanner while running
DEVICE=$(scanimage -L 2>/dev/null | sed -n "s/^device \`\([^']*\)'.*/\1/p" | head -1)
if [[ -z $DEVICE ]]; then
  info "SANE can't see a scanner. What the USB bus shows:"
  sane-find-scanner -q 2>/dev/null | sed 's/^/    /' || true
  fail "no scanner found. See 'The scanner isn't found' in docs/ASSISTANT.md."
fi
MODEL=$(cut -d: -f2 <<<"$DEVICE")
SLUG=$(tr '[:upper:]' '[:lower:]' <<<"$MODEL" | sed 's/[^a-z0-9]\{1,\}/-/g; s/^-//; s/-$//')
info "Found: $MODEL  ($DEVICE)"

# --- 3. scanner settings ------------------------------------------------------------
bold "3/7  Working out the scanner's settings"
PROFILE=$HERE/scanners/$SLUG.conf
NEW_PROFILE=""
if [[ -r $PROFILE ]]; then
  info "This model is known: using scanners/$SLUG.conf"
else
  info "This model hasn't been set up with post-scan before, so we'll find out how it works."
  info "In a moment you'll be asked to press the button on the scanner that you'd"
  info "like to start scans with."
  PROFILE=/tmp/post-scan-$SLUG.conf
  python3 bin/post-scan-discover.py --device "$DEVICE" --out "$PROFILE" \
    || info "The button test didn't find a button; scans will need a fix later (see the guide)."
  NEW_PROFILE=$PROFILE
fi
# shellcheck disable=SC1090
. "$PROFILE"
info "Feeder: $SCAN_SOURCE   Colour mode: $SCAN_MODE   Button: ${SCAN_BUTTON:-none}"

# --- 4. your settings --------------------------------------------------------------
bold "4/7  Your settings"
info "These are stored in $CONFIG, readable only by the scanner service and root."
echo
info "Summaries use the Claude API. Create a key at https://platform.claude.com"
info "(about \$5 of credit lasts years). Leave it empty to skip summaries for now."
API_KEY=$(ask_secret "Claude API key" "$(current ANTHROPIC_API_KEY)")
echo
info "Who lives here, and how does post address them? One person at a time,"
info "e.g. name 'Sam', variants 'Samantha Smith; Mrs S Smith'. Empty name to finish."
HOUSEHOLD=""
EXISTING_HH=$(current HOUSEHOLD)
if [[ -n $EXISTING_HH ]] && ! grep -q '^Alex: Alex Smith' <<<"$EXISTING_HH"; then
  info "Currently:"; sed 's/^/      /' <<<"$EXISTING_HH"
  yesno "Keep this list?" && HOUSEHOLD=$EXISTING_HH
fi
while [[ -z $HOUSEHOLD ]] || [[ ${ADDING:-} == 1 ]]; do
  name=$(ask "Name (empty to finish)" "")
  [[ -z $name ]] && break
  variants=$(ask "How post addresses $name (separate with ;)" "")
  HOUSEHOLD+="${HOUSEHOLD:+$'\n'}$name: $variants"
  ADDING=1
done
echo
info "Anything the summariser should know about how you deal with post? For example:"
info "'Utility bills are paid by Direct Debit: routine ones can be ignored.'"
POST_NOTES=$(ask "Notes (Enter for none)" "$(current POST_NOTES)")
echo
info "Email: the scanner sends each letter from an account that exists only for"
info "this (a separate Gmail account with an app password), never your own."
SMTP_HOST=$(ask "Mail server" "$(current SMTP_HOST)")
SMTP_HOST=${SMTP_HOST:-smtp.gmail.com}
SMTP_PORT=$(ask "Port (465 or 587)" "$(current SMTP_PORT)")
SMTP_PORT=${SMTP_PORT:-465}
SMTP_USER=$(ask "Sending account (e.g. myhouse.post@gmail.com)" "$(current SMTP_USER)")
SMTP_PASSWORD=$(ask_secret "App password for that account" "$(current SMTP_PASSWORD)")
MAIL_TO=$(ask "Send letters to (e.g. you+scanned@gmail.com)" "$(current MAIL_TO)")

# --- 5. write config, install pipeline ------------------------------------------------
bold "5/7  Saving settings and installing the pipeline"
install -d -m 750 -o root -g scanner /etc/post-scan
[[ -e $CONFIG ]] && cp -p "$CONFIG" "$CONFIG.bak" && info "Previous settings kept in $CONFIG.bak"
export SCANNER_DEVICE=$DEVICE SCANNER_MODEL SCAN_SOURCE SCAN_MODE SCAN_BUTTON SCAN_EXTRA_OPTS \
  PAGE_WIDTH_MM PAGE_HEIGHT_MM ANTHROPIC_API_KEY=$API_KEY HOUSEHOLD SMTP_HOST SMTP_PORT \
  SMTP_USER SMTP_PASSWORD MAIL_FROM="Post scanner <$SMTP_USER>" MAIL_TO POST_NOTES
python3 - config.example "$CONFIG.bak" > "$CONFIG.new" <<'PY'
# Start from config.example; keep any setting from the previous config; then
# apply the answers given above.
import os, re, shlex, subprocess, sys
answered = ["SCANNER_DEVICE", "SCANNER_MODEL", "SCAN_SOURCE", "SCAN_MODE", "SCAN_BUTTON",
            "SCAN_EXTRA_OPTS", "PAGE_WIDTH_MM", "PAGE_HEIGHT_MM", "ANTHROPIC_API_KEY",
            "HOUSEHOLD", "POST_NOTES", "SMTP_HOST", "SMTP_PORT", "SMTP_USER",
            "SMTP_PASSWORD", "MAIL_FROM", "MAIL_TO"]
text = open(sys.argv[1]).read()
old = {}
if os.path.exists(sys.argv[2]):
    out = subprocess.run(["env", "-i", "bash", "-c", 'set -a; . "$1"; env -0', "_", sys.argv[2]],
                         capture_output=True, text=True).stdout
    old = dict(item.split("=", 1) for item in out.split("\0") if "=" in item)
for k in re.findall(r"^([A-Z_]+)=", text, flags=re.M):
    if k in answered:
        v = os.environ.get(k, "")
    elif k in old:
        v = old[k]
    else:
        continue
    # replace "KEY=..." including a quoted value that may span several lines
    text = re.sub(rf"^{k}=('[^']*'|\S*)[^\n]*", lambda m: f"{k}={shlex.quote(v)}",
                  text, count=1, flags=re.M)
print(text, end="")
PY
install -m 640 -o root -g scanner "$CONFIG.new" "$CONFIG" && rm -f "$CONFIG.new"
./install.sh >/dev/null
info "Installed post-scan $(cat version.txt)."

# --- 6. connect the button and keep the computer awake --------------------------------
bold "6/7  Connecting the scan button"
[[ -e $SCANBD_CONF.orig ]] || cp -p "$SCANBD_CONF" "$SCANBD_CONF.orig"
BUTTON=${SCAN_BUTTON:-scan} python3 - "$SCANBD_CONF" <<'PY'
import os, re, sys
path = sys.argv[1]; button = os.environ["BUTTON"]
s = open(path).read()
m = re.search(r"action scan \{", s)
if not m:
    sys.exit("couldn't find 'action scan' in scanbd.conf")
start = m.end()                  # find the matching closing brace
depth = 1
for end in range(start, len(s)):
    depth += {"{": 1, "}": -1}.get(s[end], 0)
    if depth == 0:
        break
block = s[start:end]
block = re.sub(r'filter\s*=\s*"[^"]*"', f'filter = "^{re.escape(button)}$"', block, count=1)
block = re.sub(r"from-value\s*=\s*\d+", "from-value = 0", block, count=1)
block = re.sub(r"to-value\s*=\s*\d+", "to-value   = 1", block, count=1)
block = re.sub(r'script\s*=\s*"[^"]*"', 'script = "post-scan.sh"', block, count=1)
s = s[:start] + block + s[end:]
s = re.sub(r"^(\s*scriptdir\s*=\s*).*$", r"\1/etc/scanbd/scripts", s, count=1, flags=re.M)
open(path, "w").write(s)
PY
systemctl enable --now scanbd >/dev/null 2>&1 || fail "scanbd wouldn't start: see journalctl -u scanbd"
info "The '${SCAN_BUTTON:-scan}' button now starts a scan."

echo
info "The scan button only works while this computer is awake."
if systemctl is-enabled sleep.target 2>/dev/null | grep -q masked; then
  info "Sleep is already switched off."
elif yesno "Stop this computer from sleeping or suspending (recommended)?"; then
  systemctl mask -q sleep.target suspend.target hibernate.target hybrid-sleep.target
  if [[ -d /proc/acpi/button/lid ]]; then
    mkdir -p /etc/systemd/logind.conf.d
    printf '[Login]\nHandleLidSwitch=ignore\nHandleLidSwitchExternalPower=ignore\n' \
      > /etc/systemd/logind.conf.d/post-scan.conf
    info "Closing the laptop lid will no longer send it to sleep (after a restart)."
  fi
  info "Sleep and suspend are switched off."
fi

# --- 7. test, and share a new scanner profile ----------------------------------------
bold "7/7  Testing"
if [[ -n $SMTP_USER && -n $MAIL_TO ]]; then
  # shellcheck disable=SC1090
  if ( set -a; . "$CONFIG"; set +a; python3 bin/post-email.py --test ); then
    info "Test email sent to $MAIL_TO. Check your inbox, and your spam folder."
  else
    info "The test email failed: check the account, app password and server above,"
    info "then run setup again."
  fi
else
  info "Email isn't set up, so scanned letters will stay in /srv/post/done."
fi

if [[ -n $NEW_PROFILE ]]; then
  bold "Share your scanner's settings (optional)"
  info "post-scan didn't know the $MODEL before. If scanning works, sending its"
  info "settings back means the next person with this scanner skips the button test."
  info "Open this link while signed in to GitHub. It proposes the new file as a"
  info "pull request (GitHub makes your own copy of the project first if needed):"
  echo
  SLUG=$SLUG REPO=$REPO python3 - "$NEW_PROFILE" <<'PY'
import os, sys, urllib.parse
content = open(sys.argv[1]).read()
q = urllib.parse.urlencode({"filename": f"scanners/{os.environ['SLUG']}.conf",
                            "value": content,
                            "message": f"feat(scanner): add profile for {os.environ['SLUG']}"})
print(f"    https://github.com/{os.environ['REPO']}/new/main?{q}\n")
print("  Or, to send it without making a pull request, open an issue instead:\n")
body = "Settings found by setup.sh:\n\n```\n" + content + "```\n"
q = urllib.parse.urlencode({"title": f"Scanner profile: {os.environ['SLUG']}", "body": body})
print(f"    https://github.com/{os.environ['REPO']}/issues/new?{q}")
PY
  cp "$NEW_PROFILE" "/home/$ME/post-scan-$SLUG.conf" 2>/dev/null && \
    info "(A copy is saved as ~/post-scan-$SLUG.conf.)"
fi

bold "All done."
info "Put a letter in the scanner and press the ${SCAN_BUTTON:-scan} button."
info "Watch what happens with:  journalctl -f -t post-scan -t post-worker"
if [[ $ME != root ]]; then
  info "Log out and back in once, so '$ME' can use the scanner directly."
fi
