#!/usr/bin/env bash
# platform.* (Raspberry Pi firmware and kernel settings), run by kioskctl apply. Changes apply after a reboot.
#   platform.config_txt: ["hdmi_group=1", "dtoverlay=..."]   extra config.txt lines (block "kiosk:user")
#   platform.cmdline: ["usbcore.autosuspend=-1"]            extra kernel arguments ("-word" removes one)
#   platform.force_outputs: ["HDMI-A-1:1920x1080@60"]         treat these outputs as connected with this mode, so
#                                                              X starts with a screen even when the monitor is off
#                                                              or plugged in later (kernel video=...D)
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
video=()
for o in "${outs[@]}"; do
    [[ "$o" =~ ^[A-Za-z]+-[A-Z]?-?[0-9]+:[0-9]+x[0-9]+(@[0-9]+)?$ ]] || { warn "platform.force_outputs: '$o' is not like HDMI-A-1:1920x1080@60"; continue; }
    video+=("video=${o}D")
done
rc=0; platform_cmdline_set outputs "${video[@]}" || rc=$?
case "$rc" in 0) log "cmdline.txt: forced outputs: ${outs[*]:-none}"; changed=1 ;; 2) warn "could not write cmdline.txt" ;; esac

[ "$changed" = 1 ] && log "firmware settings changed: reboot to apply"
exit 0
