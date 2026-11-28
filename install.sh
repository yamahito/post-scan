#!/bin/bash
# Install or update the scanned-post pipeline. Run from the repo: sudo ./install.sh
set -euo pipefail
cd "$(dirname "$0")"

install -d -o saned -g scanner -m 2775 /srv/post/{scanning,inbox,work,done,failed,retry}
install -m 755 bin/post-process.py bin/post-summarise.py bin/post-email.py bin/post-worker.sh /usr/local/bin/
install -d /etc/scanbd/scripts
install -m 755 scanbd/post-scan.sh /etc/scanbd/scripts/

# Configuration: install the example only if there's no real config yet
install -d -m 750 -o root -g scanner /etc/post-scan
if [[ ! -e /etc/post-scan/config ]]; then
  install -m 640 -o root -g scanner config.example /etc/post-scan/config
  echo "Created /etc/post-scan/config from config.example: check it."
fi

install -m 644 systemd/post-worker.{path,service,timer} /etc/systemd/system/
systemctl daemon-reload
systemctl reset-failed post-worker.service post-worker.path 2>/dev/null || true
systemctl enable post-worker.path post-worker.timer
systemctl restart post-worker.path post-worker.timer

install -D -m 644 version.txt /usr/local/share/post-scan/VERSION
echo "Installed post-scan $(cat version.txt). Follow progress with: journalctl -f -t post-scan -t post-worker"
