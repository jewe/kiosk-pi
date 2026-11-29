#!/usr/bin/env bash
# Raspberry Pi preconditions, run first by setup.sh: 64-bit Raspberry Pi OS, kiosk state directory, Pi tools.
set -euo pipefail
source /opt/kiosksystem/lib/common.sh
LOG_TAG="pi"

arch="$(dpkg --print-architecture)"
[ "$arch" = arm64 ] || die "Raspberry Pi OS 64-bit (arm64) is required, this is $arch"
grep -rqs 'archive.raspberrypi.com' /etc/apt/sources.list /etc/apt/sources.list.d/ \
    || warn "the Raspberry Pi apt archive is missing: firmware, kernel and Chromium updates come from there"
[ -f "${PI_FIRMWARE}/config.txt" ] || die "${PI_FIRMWARE}/config.txt not found (not a Raspberry Pi OS image?)"
install -d -m 0755 "$PI_STATE_DIR" "$PI_STATE_DIR/cmdline.d"
# vcgencmd (power and temperature), growpart (data partition) and the firmware updater
apt_install raspi-utils cloud-guest-utils rpi-eeprom
mem_mb="$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)"
[ "$mem_mb" -ge 1500 ] || warn "$(pi_model) has ${mem_mb} MB RAM: fine for static, video and slideshow apps and light pages; heavy web apps need a Pi 4/5 with 2 GB or more"
log "$(pi_model), Raspberry Pi OS $(. /etc/os-release; echo "$VERSION_CODENAME") $arch, ${mem_mb} MB RAM"

# default config with the Pi's browser (core/10_config.sh leaves an existing config untouched)
if [ ! -f "$KIOSK_CONFIG" ]; then
    install -d -m 0755 "$(dirname "$KIOSK_CONFIG")"
    sed -E 's/^(  browser:[[:space:]]*)chrome([[:space:]]|$)/\1chromium\2/' "${KIOSK_SYS}/config/kiosk.default.yaml" > "$KIOSK_CONFIG"
    chmod 0644 "$KIOSK_CONFIG"
    log "default config written to $KIOSK_CONFIG (chrome.browser: chromium)"
fi
