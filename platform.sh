#!/usr/bin/env bash
# Platform hooks for the Raspberry Pi 3/4/5 with Raspberry Pi OS Lite 64-bit (Debian trixie).
# Sourced by the core's lib/platform.sh after lib/platform-pc.sh; every function here replaces the PC hook
# of the same name. The hook contracts are documented at the top of the core's lib/platform-pc.sh.
#
# What differs from the PC:
#   boot loader   the firmware reads /boot/firmware/config.txt and the one-line cmdline.txt (no GRUB)
#   initramfs     initramfs-tools; the root overlay is the overlayroot package (kernel argument overlayroot=)
#   GPU           VideoCore (vc4/v3d KMS), Xorg modesetting with glamor, no VA-API
#   browser       Chromium from the Raspberry Pi archive; Google Chrome does not exist for Linux on ARM
#   updates       Debian security archive plus the Raspberry Pi archive (kernel and firmware come from there)
#   power         an undersized power supply is the most common Pi failure: metrics, status, alerts
#
# Hooks taken over from the PC unchanged (tests/hooks.sh checks that every core hook is either defined here
# or named on this line):
# inherits: (none)

PI_FIRMWARE="${PI_FIRMWARE:-/boot/firmware}"
PI_STATE_DIR="${PI_STATE_DIR:-/etc/kiosk}"

platform_name() { echo pi; }

# pi_model → "Raspberry Pi 4 Model B Rev 1.5"
pi_model() { tr -d '\0' < /proc/device-tree/model 2>/dev/null || echo unknown; }

# --- kernel command line -------------------------------------------------------------------------------
# cmdline.txt is a single line. The line as it was before the kiosk touched it is kept in
# /etc/kiosk/cmdline.base, each group's words in /etc/kiosk/cmdline.d/<group> (one per line, "-word" removes),
# and cmdline.txt is rebuilt as: base words minus removed words plus added words, in group order.
# A lasting manual change goes into cmdline.base (or into config platform.cmdline), not into cmdline.txt.
_pi_cmdline_set() {
    local group="$1"; shift
    local f="${PI_FIRMWARE}/cmdline.txt" base="${PI_STATE_DIR}/cmdline.base" d="${PI_STATE_DIR}/cmdline.d"
    local g w new
    local -a words=() add=() del=() out=()
    [ -f "$f" ] || return 2
    mkdir -p "$d"
    [ -s "$base" ] || tr -s ' \t\n' '   ' < "$f" | sed 's/^ //; s/ $//' > "$base"
    if [ $# -eq 0 ]; then rm -f "$d/$group"; else printf '%s\n' "$@" > "$d/$group"; fi
    read -ra words < "$base"
    for g in "$d"/*; do
        [ -f "$g" ] || continue
        while read -r w; do case "$w" in -*) del+=("${w#-}") ;; ?*) add+=("$w") ;; esac; done < "$g"
    done
    for w in "${words[@]}" "${add[@]}"; do
        case " ${del[*]} " in *" $w "*) continue ;; esac
        case " ${out[*]} " in *" $w "*) continue ;; esac
        out+=("$w")
    done
    new="${out[*]}"
    # never write a line the firmware cannot boot from
    case " $new " in *" root="*) ;; *) echo "refusing cmdline without root=: $new" >&2; return 2 ;; esac
    [ "$new" = "$(tr -d '\n' < "$f")" ] && return 1
    cp -f "$f" "${f}.kiosk-prev" 2>/dev/null || true
    printf '%s\n' "$new" > "${f}.kiosk-new" && mv -f "${f}.kiosk-new" "$f" && sync || return 2
    return 0
}
platform_cmdline_set() {
    # the group files live on the real root; cmdline.txt is on the FAT partition, writable in every mode
    if overlayroot_active; then
        run_on_real_root bash -c 'source /opt/kiosksystem/lib/common.sh && _pi_cmdline_set "$@"' _ "$@"
    else
        _pi_cmdline_set "$@"
    fi
}

# overlayroot (initramfs-tools): recurse=0 overlays only /, so /boot/firmware stays writable (the mode can be
# switched back) and the data partition at /opt/kiosk stays persistent, as with rd.overlay on the PC.
# "disabled" for rw: the kernel argument wins over any overlayroot.conf baked into the initramfs.
platform_overlay_args() { if [ "$1" = on ]; then echo "overlayroot=tmpfs:recurse=0"; else echo "overlayroot=disabled"; fi; }

# no deep C-states to switch off on the Pi's Cortex-A cores
platform_low_latency_args() { :; }

# --- config.txt: blocks owned by the kiosk, each between marker lines, always under an [all] filter ------
# pi_config_block <name> [line...]   no lines = remove the block. 0 changed, 1 unchanged, 2 failed.
pi_config_block() {
    local name="$1"; shift
    local f="${PI_FIRMWARE}/config.txt" begin="# >>> kiosk:${name}" end="# <<< kiosk:${name}" tmp cur want=""
    [ -f "$f" ] || return 2
    cur="$(awk -v b="$begin" -v e="$end" '$0==b{p=1} p{print} $0==e{p=0}' "$f")"
    [ $# -gt 0 ] && want="$(printf '%s\n' "$begin" "[all]" "$@" "$end")"
    [ "$cur" = "$want" ] && return 1
    tmp="$(mktemp)"
    awk -v b="$begin" -v e="$end" '$0==b{skip=1} !skip{print} $0==e{skip=0}' "$f" > "$tmp"
    [ -n "$want" ] && printf '%s\n' "$want" >> "$tmp"
    cp -f "$f" "${f}.kiosk-prev" 2>/dev/null || true
    cat "$tmp" > "$f" && rm -f "$tmp" && sync || return 2
    return 0
}

platform_splash_setup() {
    _pi_cmdline_set_logged branding "quiet boot with splash" quiet splash plymouth.ignore-serial-consoles loglevel=3 vt.global_cursor_default=0 logo.nologo
}
_pi_cmdline_set_logged() {
    local group="$1" msg="$2" rc=0; shift 2
    platform_cmdline_set "$group" "$@" || rc=$?
    case "$rc" in 0) log "$msg (after the next reboot)" ;; 2) warn "could not change cmdline.txt ($group)" ;; esac
    return 0
}

platform_boot_tune() {
    # no rainbow square from the firmware, no extra wait before the kernel
    local rc=0
    pi_config_block boot "disable_splash=1" "boot_delay=0" || rc=$?
    case "$rc" in 0) log "config.txt: firmware splash off, boot_delay 0" ;; 2) warn "could not write config.txt" ;; esac
    return 0
}

platform_gpu_setup() {
    # Pi 3/4/5 all drive the screen through the vc4 KMS driver (dtoverlay=vc4-kms-v3d, Pi OS default)
    if ! grep -qE '^[[:space:]]*dtoverlay=vc4-kms-v3d' "${PI_FIRMWARE}/config.txt" 2>/dev/null; then
        pi_config_block kms "dtoverlay=vc4-kms-v3d" "max_framebuffers=2" && log "config.txt: vc4 KMS enabled (reboot)"
    fi
    log "$(pi_model): vc4 KMS, Xorg modesetting with glamor"
    install -m 0644 "${KIOSK_SYS}/display/xorg.conf.d/20-kiosk-modesetting.conf" /etc/X11/xorg.conf.d/
}

platform_performance_boot() { :; }

# WLAN power saving makes the Pi's onboard WLAN drop packets and SSH lag; a kiosk is always powered
platform_performance_apply() {
    if write_file /etc/NetworkManager/conf.d/20-kiosk-wifi-powersave.conf <<'NM'
[connection]
wifi.powersave = 2
NM
    then
        systemctl reload NetworkManager 2>/dev/null || true
        log "WLAN power saving off (applies on the next reconnect)"
    fi
    return 0
}

# --- browser --------------------------------------------------------------------------------------------
platform_browsers() { echo chromium; }
platform_browser_install() {
    [ "$1" = chromium ] || return 1
    dpkg-query -W -f='${Status}' chromium 2>/dev/null | grep -q "install ok installed" && return 0
    apt_update_once
    # without recommends: rpi-chromium-mods would add --force-renderer-accessibility (slower rendering) and bookmarks
    apt_install chromium
}
# no VA-API on VideoCore; Chromium's V4L2 decoder needs no feature switch
platform_chrome_features() { :; }

# --- unattended upgrades: Debian security plus the Raspberry Pi archive (kernel, firmware, bootloader) ----
platform_update_origins() {
    printf '%s\n' '#clear Unattended-Upgrade::Origins-Pattern;' 'Unattended-Upgrade::Origins-Pattern {' \
        '    "origin=Debian,codename=${distro_codename}-security,label=Debian-Security";' \
        '    "origin=Raspberry Pi Foundation,codename=${distro_codename}";'
    [ "$1" = true ] || printf '%s\n' \
        '    "origin=Debian,codename=${distro_codename},label=Debian";' \
        '    "origin=Debian,codename=${distro_codename}-updates";'
    printf '%s\n' '};'
}

# --- power supply and throttling (vcgencmd get_throttled) -----------------------------------------------
# bits: 0 under-voltage now, 1 ARM frequency capped now, 2 throttled now, 3 soft temperature limit now,
#       16-19 the same "has occurred since boot"
pi_throttled() { vcgencmd get_throttled 2>/dev/null | sed -n 's/^throttled=//p'; }
# pi_power_text <hex> → "ok" or a readable list
pi_power_text() {
    local v=$(( ${1:-0} )) now=() seen=()
    [ $((v & 0x1)) -ne 0 ] && now+=("UNDER-VOLTAGE"); [ $((v & 0x4)) -ne 0 ] && now+=("throttled")
    [ $((v & 0x2)) -ne 0 ] && now+=("frequency capped"); [ $((v & 0x8)) -ne 0 ] && now+=("temperature limit")
    [ $((v & 0x10000)) -ne 0 ] && seen+=("under-voltage"); [ $((v & 0x40000)) -ne 0 ] && seen+=("throttling")
    [ $((v & 0x20000)) -ne 0 ] && seen+=("frequency cap"); [ $((v & 0x80000)) -ne 0 ] && seen+=("temperature limit")
    if [ ${#now[@]} -eq 0 ] && [ ${#seen[@]} -eq 0 ]; then echo ok; return; fi
    local n s; n="$(printf '%s, ' "${now[@]}")"; s="$(printf '%s, ' "${seen[@]}")"; n="${n%, }"; s="${s%, }"
    printf '%s%s' "${n:+now: $n}" "${s:+${n:+; }since boot: $s}"
    [ $((v & 0x10001)) -ne 0 ] && printf ' - power supply too weak (Pi 3: 5.1 V 2.5 A, Pi 4: 5.1 V 3 A, Pi 5: 5.1 V 5 A)'
    echo
}
platform_metrics() {
    local t v; t="$(pi_throttled)"
    [ -n "$t" ] || { echo '{}'; return 0; }
    v=$(( t ))
    jq -c -n --arg t "$t" --argjson uv $((v & 1)) --argjson uvs $(((v >> 16) & 1)) --argjson th $(((v >> 2) & 1)) --argjson ths $(((v >> 18) & 1)) \
        '{throttled:$t, undervoltage:($uv == 1), undervoltage_seen:($uvs == 1), throttling:($th == 1), throttling_seen:($ths == 1)}'
}
platform_status() {
    local t; t="$(pi_throttled)"
    echo "model: $(pi_model), $(awk '/MemTotal/ {printf "%.1f GB RAM", $2/1048576}' /proc/meminfo)"
    [ -n "$t" ] && echo "power: $(pi_power_text "$t") ($t)"
    return 0
}
