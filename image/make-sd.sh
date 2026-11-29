#!/usr/bin/env bash
# Writes a Raspberry Pi OS Lite 64-bit image to an SD card / USB SSD and prepares its first boot as a kiosk:
# host name, admin user with your SSH key, optional WLAN, root + data partition, both repos cloned.
# Runs on macOS (or Linux). Get the image from https://www.raspberrypi.com/software/operating-systems/
# ("Raspberry Pi OS Lite", 64-bit, trixie or newer).
#
#   ./make-sd.sh --image ~/Downloads/2026-10-06-raspios-trixie-arm64-lite.img.xz --hostname kiosk-pi-01 --disk /dev/disk4
#     [--key ~/.ssh/id_ed25519.pub] [--user kioskadmin] [--password-hash '$6$...']
#     [--wifi SSID [--country DE]]           asks for the WLAN key (or takes it from $WIFI_PSK)
#     [--root-size 8G]                       the rest of the disk becomes /opt/kiosk when >= 2 GiB remain
#     [--timezone Europe/Berlin] [--keyboard de] [--auto-setup]
#     [--core-repo URL] [--platform-repo URL]
#   ./make-sd.sh ... --boot /Volumes/bootfs  only add the first-boot files to a card flashed already (Raspberry Pi Imager)
#   ./make-sd.sh ... (neither --disk nor --boot)  render the files to image/out/<hostname>/ only
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

image="" hostname="" disk="" boot="" key="${HOME}/.ssh/id_ed25519.pub" user="kioskadmin" hash="" wifi="" country="DE"
root_size="8G" timezone="Europe/Berlin" keyboard="de" auto_setup=0
core_repo="https://github.com/jewe/kiosk.git" platform_repo="https://github.com/jewe/kiosk-pi.git"
while [ $# -gt 0 ]; do
    case "$1" in
        --image) image="$2"; shift 2 ;;            --hostname) hostname="$2"; shift 2 ;;
        --disk) disk="$2"; shift 2 ;;              --boot) boot="$2"; shift 2 ;;
        --key) key="$2"; shift 2 ;;                --user) user="$2"; shift 2 ;;
        --password-hash) hash="$2"; shift 2 ;;     --wifi) wifi="$2"; shift 2 ;;
        --country) country="$2"; shift 2 ;;        --root-size) root_size="$2"; shift 2 ;;
        --timezone) timezone="$2"; shift 2 ;;      --keyboard) keyboard="$2"; shift 2 ;;
        --auto-setup) auto_setup=1; shift ;;
        --core-repo) core_repo="$2"; shift 2 ;;    --platform-repo) platform_repo="$2"; shift 2 ;;
        -h|--help) sed -n '2,17p' "$0"; exit 0 ;;
        *) echo "unknown option $1" >&2; exit 1 ;;
    esac
done
[[ "$hostname" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || { echo "--hostname is required (a-z 0-9 -)" >&2; exit 1; }
[ -f "$key" ] || { echo "ssh public key not found: $key (use --key)" >&2; exit 1; }
[[ "$root_size" =~ ^[0-9]+G$ ]] || { echo "--root-size must be like 8G" >&2; exit 1; }
[ -z "$disk" ] || [ -f "$image" ] || { echo "--image <raspios-lite-arm64.img[.xz]> is required with --disk" >&2; exit 1; }

if [ -z "$hash" ]; then
    echo "Password for '$user' (console login only, SSH is key-only):"
    read -r -s pw1; echo "again:"; read -r -s pw2
    [ "$pw1" = "$pw2" ] && [ -n "$pw1" ] || { echo "passwords differ or empty" >&2; exit 1; }
    hash="$(printf '%s' "$pw1" | openssl passwd -6 -stdin)"
fi
psk=""
if [ -n "$wifi" ]; then
    psk="${WIFI_PSK:-}"
    [ -n "$psk" ] || { echo "WLAN key for '$wifi':"; read -r -s psk; }
    [ "${#psk}" -ge 8 ] || { echo "WLAN key must have at least 8 characters" >&2; exit 1; }
fi

# --- render ---
out="$here/out/$hostname"; mkdir -p "$out"; chmod 0700 "$here/out" "$out"
HOSTNAME_="$hostname" USER_="$user" HASH_="$hash" KEY_="$(tr -d '\n' < "$key")" TZ_="$timezone" KB_="$keyboard" \
python3 -I - "$here/user-data.template" "$out/user-data" <<'PY'
import os, sys
t = open(sys.argv[1]).read()
for k, v in {"__HOSTNAME__": "HOSTNAME_", "__USERNAME__": "USER_", "__PASSWORD_HASH__": "HASH_", "__SSH_KEY__": "KEY_",
             "__TIMEZONE__": "TZ_", "__KEYBOARD__": "KB_"}.items():
    t = t.replace(k, os.environ[v])
open(sys.argv[2], "w").write(t)
PY
printf 'instance-id: kiosk-%s-%s\nlocal-hostname: %s\n' "$hostname" "$(date +%Y%m%d%H%M%S)" "$hostname" > "$out/meta-data"
WIFI_="$wifi" PSK_="$psk" COUNTRY_="$country" python3 -I - "$out/network-config" <<'PY'
import json, os, sys
# JSON is valid YAML: no quoting problems with SSIDs or keys
net = {"version": 2, "ethernets": {"eth0": {"dhcp4": True, "optional": True}}}
if os.environ["WIFI_"]:
    net["wifis"] = {"wlan0": {"dhcp4": True, "optional": True, "regulatory-domain": os.environ["COUNTRY_"],
                              "access-points": {os.environ["WIFI_"]: {"password": os.environ["PSK_"]}}}}
open(sys.argv[1], "w").write("network: " + json.dumps(net, indent=2) + "\n")
PY
printf 'ROOT_SIZE=%q\nCORE_REPO=%q\nPLATFORM_REPO=%q\nAUTO_SETUP=%q\n' "$root_size" "$core_repo" "$platform_repo" "$auto_setup" > "$out/kiosk-firstboot.env"
cp "$here/firstboot.sh" "$out/kiosk-firstboot.sh"
chmod 0600 "$out"/*
echo "rendered: $out (user-data, meta-data, network-config, kiosk-firstboot.sh/.env)${wifi:+; contains the WLAN key, git-ignored}"

# install_boot <mounted boot partition>: first-boot files, cmdline without the full-disk resize
install_boot() {
    local b="$1"
    [ -f "$b/cmdline.txt" ] && [ -f "$b/config.txt" ] || { echo "$b is not a Raspberry Pi boot partition" >&2; exit 1; }
    grep -q 'raspberrypi-sys-mods/firstboot' "$b/cmdline.txt" && { echo "this image uses the old firstboot (bookworm or older): use a trixie (cloud-init) image" >&2; exit 1; }
    cp "$out/user-data" "$out/meta-data" "$out/network-config" "$out/kiosk-firstboot.sh" "$out/kiosk-firstboot.env" "$b/"
    # "resize" makes the initramfs grow the root to the whole disk on first boot; kiosk-firstboot.sh sizes it instead
    local line; line="$(tr -d '\n' < "$b/cmdline.txt" | tr -s ' ' '\n' | grep -vx 'resize' | grep -v '^cfg80211.ieee80211_regdom=' | tr '\n' ' ' | sed 's/ $//')"
    printf '%s cfg80211.ieee80211_regdom=%s\n' "$line" "$country" > "$b/cmdline.txt"
    sync
    echo "boot partition prepared: $b"
}

if [ -n "$boot" ]; then install_boot "$boot"; fi
if [ -n "$disk" ]; then
    [ "$(uname)" = Darwin ] || { echo "--disk is implemented for macOS; on Linux flash with dd and use --boot" >&2; exit 1; }
    info="$(diskutil info "$disk")" || exit 1
    grep -qE 'Device Location: +External|Removable Media: +(Removable|Yes)' <<<"$info" || { echo "$disk is not an external/removable disk, refusing" >&2; exit 1; }
    grep -E 'Device / Media Name|Disk Size|Device Location' <<<"$info"
    echo "This will ERASE $disk and write $(basename "$image")."
    read -r -p "type YES to continue: " ok; [ "$ok" = YES ] || exit 1
    diskutil unmountDisk "$disk" >/dev/null
    rdisk="${disk/\/dev\/disk//dev/rdisk}"
    echo "writing (sudo dd, a few minutes)..."
    case "$image" in
        *.xz) xz -dc "$image" | sudo dd of="$rdisk" bs=4m ;;
        *.gz) gzip -dc "$image" | sudo dd of="$rdisk" bs=4m ;;
        *)    sudo dd if="$image" of="$rdisk" bs=4m ;;
    esac
    sync; sleep 2
    diskutil mountDisk "$disk" >/dev/null || true
    for _ in $(seq 1 20); do [ -f /Volumes/bootfs/cmdline.txt ] && break; sleep 1; done
    install_boot /Volumes/bootfs
    diskutil eject "$disk" >/dev/null && echo "done: put the card into the Pi and power it on; first boot takes a few minutes (log: /var/log/kiosk-firstboot.log)"
fi
