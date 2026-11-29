#!/usr/bin/env bash
# platform.* (Raspberry Pi firmware and kernel settings), run by kioskctl apply. Changes apply after a reboot.
#   platform.config_txt: ["hdmi_group=1", "dtoverlay=..."]   extra config.txt lines (block "kiosk:user")
#   platform.cmdline: ["usbcore.autosuspend=-1"]            extra kernel arguments ("-word" removes one)
#   platform.force_outputs: ["HDMI-A-1:1920x1080@60"]         treat these outputs as connected with this mode, so
#                                                              X starts with a screen even when the monitor is off,
#                                                              plugged in later or missing (kernel video=...MR@..D
#                                                              plus an Xorg PreferredMode)
set -uo pipefail
source /opt/kiosksystem/lib/common.sh
LOG_TAG="firmware"
changed=0

mapfile -t lines < <(cfg '(.platform.config_txt // [])[] | tostring')
rc=0; pi_config_block user "${lines[@]}" || rc=$?
case "$rc" in 0) log "config.txt: ${#lines[@]} line(s) from platform.config_txt"; changed=1 ;; 2) warn "could not write config.txt" ;; esac

mapfile -t args < <(cfg '(.platform.cmdline // [])[] | tostring')
rc=0; platform_cmdline_set user "${args[@]}" || rc=$?
case "$rc" in 0) log "cmdline.txt: platform.cmdline applied"; changed=1 ;; 2) warn "could not write cmdline.txt" ;; esac

mapfile -t outs < <(cfg '(.platform.force_outputs // [])[] | tostring')
# kernel: video=<output>:<W>x<H>MR@<rate>D forces the connector on and adds the mode, computed with CVT reduced
# blanking (1080p60 = 138.5 MHz; plain CVT is 173 MHz, above the Pi 3's HDMI limit, and gets dropped). A monitor
# with EDID still brings its own modes. Xorg: the forced mode is not "preferred" without EDID (the kernel's 1024x768
# fallback is), so a Monitor section per output makes it the one X starts with.
video=() monitors=""
for o in "${outs[@]}"; do
    [[ "$o" =~ ^([A-Za-z]+(-[A-Z])?-[0-9]+):([0-9]+x[0-9]+)(@([0-9]+))?$ ]] || { warn "platform.force_outputs: '$o' is not like HDMI-A-1:1920x1080@60"; continue; }
    conn="${BASH_REMATCH[1]}" mode="${BASH_REMATCH[3]}" rate="${BASH_REMATCH[5]:-60}"
    video+=("video=${conn}:${mode}MR@${rate}D")
    xname="${conn/-A-/-}"   # kernel HDMI-A-1 = Xorg modesetting HDMI-1
    monitors+="Section \"Monitor\"
    Identifier \"${xname}\"
    Option     \"PreferredMode\" \"${mode}\"
EndSection
"
done
rc=0; platform_cmdline_set outputs "${video[@]}" || rc=$?
case "$rc" in 0) log "cmdline.txt: forced outputs: ${outs[*]:-none}"; changed=1 ;; 2) warn "could not write cmdline.txt" ;; esac
xconf=/etc/X11/xorg.conf.d/30-kiosk-forced-outputs.conf
if [ -n "$monitors" ]; then
    printf '# platform.force_outputs (kiosk-pi services/firmware)\n%s' "$monitors" | write_file "$xconf" && changed=1
elif [ -f "$xconf" ]; then rm -f "$xconf"; changed=1; fi

[ "$changed" = 1 ] && log "firmware settings changed: reboot to apply"
exit 0
