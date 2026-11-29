#!/usr/bin/env bash
# One check of the power supply / throttling state. Reports each "since boot" bit once per boot:
# journal line (tag kiosk-power, JSON) and, with services.telegram enabled, a Telegram message.
set -uo pipefail
source /opt/kiosksystem/lib/common.sh
LOG_TAG="power"
t="$(pi_throttled)"; [ -n "$t" ] || exit 0
state=/run/kiosk-power.reported
v=$(( t )); old=$(( $(cat "$state" 2>/dev/null || echo 0) ))
new=$(( (v >> 16) & ~old & 0xF ))          # occurred-since-boot bits not reported yet
[ "$new" -ne 0 ] || exit 0
echo $(( old | new )) > "$state"
text="$(pi_power_text "$t")"
logger -t kiosk-power -- "{\"ts\":\"$(date -Is)\",\"throttled\":\"$t\",\"text\":\"${text//\"/}\"}"
warn "$text ($t)"
[ "$(cfg '.services.telegram.enabled' false)" = true ] && "${KIOSK_SYS}/services/telegram/send.sh" "" "power: $(hostname): $text" >/dev/null 2>&1
exit 0
