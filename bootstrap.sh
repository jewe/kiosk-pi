#!/usr/bin/env bash
# Step 0 on a Raspberry Pi OS Lite 64-bit that was installed without make-sd.sh (e.g. with Raspberry Pi Imager):
# installs git, clones the kiosk core and this platform repo. Then run setup.sh as usual.
#
#   curl -fsSL https://raw.githubusercontent.com/jewe/kiosk-pi/main/bootstrap.sh | sudo bash
set -euo pipefail
CORE_REPO="${CORE_REPO:-https://github.com/jewe/kiosk.git}"
PLATFORM_REPO="${PLATFORM_REPO:-https://github.com/jewe/kiosk-pi.git}"
[ "$(id -u)" -eq 0 ] || { echo "run as root (sudo)"; exit 1; }
[ "$(dpkg --print-architecture)" = arm64 ] || { echo "needs Raspberry Pi OS 64-bit (arm64)"; exit 1; }
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q --no-install-recommends git openssh-server ca-certificates curl
systemctl enable --now ssh
for pair in "$CORE_REPO /opt/kiosksystem" "$PLATFORM_REPO /opt/kiosk-platform"; do
    set -- $pair
    if [ -d "$2/.git" ]; then git -C "$2" pull --ff-only; else git clone "$1" "$2"; fi
done
echo
echo "bootstrap done. Next: sudo /opt/kiosksystem/setup.sh"
ip -4 -o addr show scope global | awk '{print "  " $2 ": " $4}'
