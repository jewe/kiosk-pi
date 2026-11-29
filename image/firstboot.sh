#!/usr/bin/env bash
# First boot of a kiosk SD card or SSD, started by cloud-init (runcmd) from the boot partition.
# Settings in kiosk-firstboot.env next to this file (written by make-sd.sh):
#   ROOT_SIZE      size of the root partition, e.g. 8G; the rest of the disk becomes the data partition
#                  (ext4, label kiosk-data, mounted at /opt/kiosk) when at least 2 GiB remain
#   CORE_REPO PLATFORM_REPO   git URLs, cloned to /opt/kiosksystem and /opt/kiosk-platform
#   AUTO_SETUP     1 = run setup.sh right away (otherwise: ssh in and run it, as on the PC)
# Log: /var/log/kiosk-firstboot.log. Safe to run again: every step checks whether it is done.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec > >(tee -a /var/log/kiosk-firstboot.log) 2>&1
ROOT_SIZE=8G CORE_REPO=https://github.com/jewe/kiosk.git PLATFORM_REPO=https://github.com/jewe/kiosk-pi.git AUTO_SETUP=0
# shellcheck disable=SC1091
[ -f "$here/kiosk-firstboot.env" ] && source "$here/kiosk-firstboot.env"
say() { echo "[kiosk-firstboot] $*"; echo "[kiosk-firstboot] $*" > /dev/tty1 2>/dev/null || true; }

# --- 1. partitions ---
# KIOSK_FB_ROOT_PART lets tests point this at a loop device instead of the running root
part="${KIOSK_FB_ROOT_PART:-$(findmnt -n -o SOURCE /)}"
pname="$(basename "$part")"; dname="$(lsblk -no pkname "$part" | head -1)"; disk="/dev/$dname"
case "$dname" in mmcblk*|nvme*|loop*) p3="${disk}p3" ;; *) p3="${disk}3" ;; esac
num="$(cat "/sys/class/block/$pname/partition" 2>/dev/null || echo 0)"
if blkid -L kiosk-data >/dev/null 2>&1 || [ -b "$p3" ]; then
    say "partitions: done before"
elif [ "$num" != 2 ]; then
    say "partitions: root is not partition 2 of $disk, left as it is"
else
    total="$(cat "/sys/block/$dname/size")"; start="$(cat "/sys/class/block/$pname/start")"; cur="$(cat "/sys/class/block/$pname/size")"
    want=$(( $(numfmt --from=iec "$ROOT_SIZE") / 512 ))
    data_start=$(( (start + want + 2047) / 2048 * 2048 ))
    if [ $(( total - data_start )) -lt $(( 2 * 1024 * 1024 * 2 )) ]; then
        say "partitions: less than 2 GiB left after a ${ROOT_SIZE} root, the root takes the whole disk (no data partition)"
        growpart "$disk" 2 && resize2fs "$part"
    elif [ "$want" -le "$cur" ]; then
        say "partitions: root is already larger than ${ROOT_SIZE}, no data partition"
    else
        say "partitions: root ${ROOT_SIZE}, data partition $(( (total - data_start) / 2048 / 1024 )) GiB at /opt/kiosk"
        echo "${data_start},,L" | sfdisk --append --no-reread --quiet "$disk" || say "sfdisk failed"
        partx -a -n 3:3 "$disk" 2>/dev/null || partx -u "$disk" || true
        growpart "$disk" 2 && resize2fs "$part"
        udevadm settle 2>/dev/null; for _ in 1 2 3 4 5; do [ -b "$p3" ] && break; sleep 1; done
        mkfs.ext4 -q -L kiosk-data "$p3"
        if [ -z "${KIOSK_FB_ROOT_PART:-}" ]; then
            mkdir -p /opt/kiosk
            grep -q ' /opt/kiosk ' /etc/fstab || echo "LABEL=kiosk-data  /opt/kiosk  ext4  defaults,noatime  0 2" >> /etc/fstab
            systemctl daemon-reload; mount /opt/kiosk
        fi
    fi
fi
[ -n "${KIOSK_FB_ROOT_PART:-}" ] && exit 0

# --- 2. repos ---
for i in $(seq 1 60); do curl -fsI -m 5 https://github.com >/dev/null 2>&1 && break; [ "$i" = 1 ] && say "waiting for the network"; sleep 5; done
command -v git >/dev/null || apt-get install -y -q git
clone() { [ -d "$2/.git" ] && { say "$2: present"; return 0; }; git clone -q "$1" "$2" && say "$2: cloned from $1" || { say "clone of $1 failed: run it by hand"; echo "$1" > "/root/KIOSK-CLONE-FAILED"; }; }
clone "$CORE_REPO" /opt/kiosksystem
clone "$PLATFORM_REPO" /opt/kiosk-platform

# --- 3. setup now, or tell how to reach the device ---
if [ "$AUTO_SETUP" = 1 ] && [ -x /opt/kiosksystem/setup.sh ]; then
    say "running setup.sh"; /opt/kiosksystem/setup.sh && say "setup done, rebooting" && systemctl reboot
fi
ip="$(hostname -I | cut -d' ' -f1)"
printf '\n==================================================\n kiosk %s ready.  ssh %s@%s\n then: sudo /opt/kiosksystem/setup.sh\n==================================================\n\n' \
    "$(hostname)" "$(getent passwd 1000 | cut -d: -f1)" "${ip:-<no IP>}" | tee /dev/tty1
