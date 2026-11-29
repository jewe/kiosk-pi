#!/usr/bin/env bash
# platform.power_alert: true (default) | false. Watches the power supply and throttling state every two
# minutes (vcgencmd get_throttled); a new problem goes to the journal (tag kiosk-power) and to Telegram.
set -uo pipefail
source /opt/kiosksystem/lib/common.sh
LOG_TAG="power"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ "$(cfg '.platform.power_alert' true)" = true ]; then
    a=0; for u in kiosk-power.service kiosk-power.timer; do
        sed "s#@DIR@#${here}#g" "$here/$u" | write_file "/etc/systemd/system/$u" && a=1
    done
    [ "$a" = 1 ] && systemctl daemon-reload
    systemctl is-enabled kiosk-power.timer >/dev/null 2>&1 || { systemctl enable --now kiosk-power.timer >/dev/null 2>&1 && log "power supply watch on"; }
else
    if [ -f /etc/systemd/system/kiosk-power.timer ]; then
        systemctl disable --now kiosk-power.timer >/dev/null 2>&1 || true
        rm -f /etc/systemd/system/kiosk-power.timer /etc/systemd/system/kiosk-power.service
        systemctl daemon-reload; log "power supply watch off"
    fi
fi
exit 0
