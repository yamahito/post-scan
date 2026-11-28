#!/bin/bash
# Install the scanned-post pipeline. Run on the Pi from this folder: sudo ./install.sh
set -euo pipefail
cd "$(dirname "$0")"
install -d -o saned -g scanner -m 2775 /srv/post/{scanning,inbox,work,done,failed}
install -m 755 post-process.py post-worker.sh /usr/local/bin/
install -m 755 post-scan.sh /etc/scanbd/scripts/
install -m 644 post-worker.path post-worker.service /etc/systemd/system/
systemctl daemon-reload
systemctl reset-failed post-worker.service post-worker.path 2>/dev/null || true
systemctl enable post-worker.path
systemctl restart post-worker.path
echo "Installed. Follow progress with: journalctl -f -t post-scan -t post-worker"
