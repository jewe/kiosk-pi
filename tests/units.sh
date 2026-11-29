#!/usr/bin/env bash
# Unit tests for the Pi's own logic, no Raspberry Pi needed (Linux; the partition test needs root and loop devices):
# cmdline.txt groups, config.txt blocks, update origins, power text, first-boot partitioning.
#   sudo tests/units.sh [core-dir]
set -uo pipefail
pi="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
core="${1:-$pi/../kiosk}"
pass=0; fail=0
t() { if [ "$2" = "$3" ]; then echo "PASS $1"; pass=$((pass+1)); else printf 'FAIL %s\n  want: %s\n  got:  %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export KIOSK_SYS="$core" KIOSK_PLATFORM_DIR="$pi" PI_FIRMWARE="$tmp/fw" PI_STATE_DIR="$tmp/etc" KIOSK_CONFIG="$tmp/kiosk.yaml"
mkdir -p "$PI_FIRMWARE"
# shellcheck disable=SC1091
source "$core/lib/common.sh"
overlayroot_active() { return 1; }   # containers have an overlay root

base="console=serial0,115200 console=tty1 root=PARTUUID=1234-02 rootfstype=ext4 fsck.repair=yes rootwait cfg80211.ieee80211_regdom=DE"
echo "$base" > "$PI_FIRMWARE/cmdline.txt"
t "platform name" pi "$(platform_name)"
t "browser" chromium "$(kiosk_browser)"
platform_cmdline_set branding quiet splash loglevel=3; t "add rc" 0 $?
t "add" "$base quiet splash loglevel=3" "$(cat "$PI_FIRMWARE/cmdline.txt")"
platform_cmdline_set branding quiet splash loglevel=3; t "same again rc" 1 $?
platform_cmdline_set splash -splash; t "remove rc" 0 $?
t "remove splash" "$base quiet loglevel=3" "$(cat "$PI_FIRMWARE/cmdline.txt")"
platform_cmdline_set overlay $(platform_overlay_args on)
t "overlay on" "$base quiet loglevel=3 overlayroot=tmpfs:recurse=0" "$(cat "$PI_FIRMWARE/cmdline.txt")"
platform_cmdline_set overlay $(platform_overlay_args off)
t "overlay off" "$base quiet loglevel=3 overlayroot=disabled" "$(cat "$PI_FIRMWARE/cmdline.txt")"
platform_cmdline_set splash; platform_cmdline_set branding; platform_cmdline_set overlay
t "all groups dropped = original" "$base" "$(cat "$PI_FIRMWARE/cmdline.txt")"
platform_cmdline_set bad -root=PARTUUID=1234-02 2>/dev/null; t "refuses to drop root=" 2 $?
t "file untouched after refusal" "$base" "$(cat "$PI_FIRMWARE/cmdline.txt")"
rm -f "$PI_STATE_DIR/cmdline.d/bad"
t "low latency unsupported" "" "$(platform_low_latency_args)"

printf '# stock\ndtparam=audio=on\n[pi5]\ndtoverlay=nospi10\n' > "$PI_FIRMWARE/config.txt"
pi_config_block boot disable_splash=1 boot_delay=0; t "block add rc" 0 $?
t "block under [all]" "$(printf '# >>> kiosk:boot\n[all]\ndisable_splash=1\nboot_delay=0\n# <<< kiosk:boot')" "$(sed -n '/kiosk:boot/,/kiosk:boot/p' "$PI_FIRMWARE/config.txt")"
pi_config_block boot disable_splash=1 boot_delay=0; t "block same rc" 1 $?
pi_config_block user hdmi_group=1; pi_config_block boot disable_splash=1
t "block replaced in place, others kept" "$(printf '# stock\ndtparam=audio=on\n[pi5]\ndtoverlay=nospi10\n# >>> kiosk:user\n[all]\nhdmi_group=1\n# <<< kiosk:user\n# >>> kiosk:boot\n[all]\ndisable_splash=1\n# <<< kiosk:boot')" "$(cat "$PI_FIRMWARE/config.txt")"
pi_config_block user; pi_config_block boot
t "blocks removed = original" "$(printf '# stock\ndtparam=audio=on\n[pi5]\ndtoverlay=nospi10')" "$(cat "$PI_FIRMWARE/config.txt")"

t "origins security" 5 "$(platform_update_origins true | wc -l | tr -d ' ')"
platform_update_origins false | grep -q 'codename=${distro_codename}-updates'; t "origins all has updates" 0 $?
t "power ok" ok "$(pi_power_text 0x0)"
t "power undervoltage" "now: UNDER-VOLTAGE, throttled; since boot: under-voltage, throttling - power supply too weak (Pi 3: 5.1 V 2.5 A, Pi 4: 5.1 V 3 A, Pi 5: 5.1 V 5 A)" "$(pi_power_text 0x50005)"

# config rules
printf 'chrome: {browser: chrome}\nplatform:\n  force_outputs: ["HDMI-A-1:1920x1080@60", "bad"]\n  power_alert: 1\n  foo: 1\n' > "$tmp/c.yaml"
out="$(yq -c . "$tmp/c.yaml" | jq -r -f "$pi/config-check.jq")"
t "config rules" "WARN: platform: unknown key 'foo'
ERROR: platform.force_outputs: 'bad' must be like HDMI-A-1:1920x1080@60
ERROR: platform.power_alert must be true or false
WARN: chrome.browser: Google Chrome does not exist for Linux on ARM, the Pi uses chromium" "$out"

# first boot partitioning on a loop device: 1 GiB fat+root image grown to a 12 GiB "card"
if [ "$(id -u)" = 0 ] && command -v sfdisk >/dev/null && command -v growpart >/dev/null; then
    # containers get a /dev snapshot without udev: a partx shim creates the partition nodes it announces
    mkdir -p "$tmp/bin"; cat > "$tmp/bin/partx" <<'SH'
#!/bin/sh
/usr/bin/partx "$@"; rc=$?
for d in "$@"; do case "$d" in /dev/loop*) n="${d#/dev/}"
  for s in /sys/class/block/"$n"p*; do
    [ -e "$s/dev" ] || continue; node="/dev/${s##*/}"; want="$(cat "$s/dev")"
    # only fix nodes that are missing or stale (wrong numbers): where udev runs, it owns them
    have="$( [ -b "$node" ] && printf '%d:%d' 0x$(stat -c %t "$node") 0x$(stat -c %T "$node") )"
    [ "$have" = "$want" ] || { rm -f "$node"; mknod "$node" b $(echo "$want" | tr ':' ' '); }
  done ;; esac; done
exit $rc
SH
    chmod +x "$tmp/bin/partx"; export PATH="$tmp/bin:$PATH"
    img="$tmp/card.img"; truncate -s 12G "$img"
    printf 'label: dos\n8192,1048576,c\n1056768,2097152,83\n' | sfdisk -q "$img"
    loop="$(losetup -fP --show "$img")"; sleep 1; partx -u "$loop" 2>/dev/null
    mkfs.ext4 -q "${loop}p2"
    printf 'ROOT_SIZE=4G\n' > "$tmp/kiosk-firstboot.env"; cp "$pi/image/firstboot.sh" "$tmp/"
    KIOSK_FB_ROOT_PART="${loop}p2" bash "$tmp/firstboot.sh" > "$tmp/fb.log" 2>&1
    grep -i 'fail\|error' "$tmp/fb.log"
    t "p2 is 4 GiB" 4194304 "$(( $(cat /sys/class/block/$(basename "$loop")p2/size) * 512 / 1024 ))"
    t "p3 label kiosk-data" kiosk-data "$(blkid -s LABEL -o value "${loop}p3" 2>/dev/null)"
    t "p3 starts aligned after p2" 0 "$(( $(cat /sys/class/block/$(basename "$loop")p3/start) % 2048 ))"
    KIOSK_FB_ROOT_PART="${loop}p2" bash "$tmp/firstboot.sh" 2>&1 | grep -q 'done before'; t "second run is a no-op" 0 $?
    losetup -d "$loop"
else
    echo "SKIP partition test (needs root, sfdisk, growpart)"
fi
echo "== $pass passed, $fail failed"
[ "$fail" = 0 ]
