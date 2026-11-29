#!/usr/bin/env bash
# Every hook of the kiosk core (platform_* functions in lib/platform-pc.sh) must be defined in platform.sh or
# named on its "# inherits:" line. Fails when the core gains a hook the Pi has not dealt with yet.
#   tests/hooks.sh [core-dir]    (default ../kiosk, the CI uses a checkout of jewe/kiosk main)
set -euo pipefail
pi="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
core="${1:-$pi/../kiosk}"
[ -f "$core/lib/platform-pc.sh" ] || { echo "core not found at $core (lib/platform-pc.sh)" >&2; exit 2; }
hooks="$(grep -oE '^platform_[a-z_]+\(\)' "$core/lib/platform-pc.sh" | tr -d '()' | sort -u)"
defined="$(grep -oE '^platform_[a-z_]+\(\)' "$pi/platform.sh" | tr -d '()' | sort -u)"
inherited="$(sed -n 's/^# inherits:[[:space:]]*//p' "$pi/platform.sh" | tr ' ,' '\n\n' | grep '^platform_' | sort -u || true)"
missing="$(comm -23 <(echo "$hooks") <(printf '%s\n%s\n' "$defined" "$inherited" | sort -u))"
extra="$(comm -13 <(echo "$hooks") <(echo "$defined"))"
[ -z "$extra" ] || echo "note: defined here but not a core hook (helper?): $(echo $extra)"
if [ -n "$missing" ]; then
    echo "FAIL: core hooks without a Pi implementation: $(echo $missing)"
    echo "      implement them in platform.sh, or list them on its '# inherits:' line when the PC version fits"
    exit 1
fi
echo "hooks: all $(echo "$hooks" | wc -l | tr -d ' ') core hooks covered"
# REQUIRES must not be newer than the core
need="$(cat "$pi/REQUIRES")"; have="$(cat "$core/VERSION")"
[ "$(printf '%s\n%s\n' "$need" "$have" | sort -V | head -1)" = "$need" ] || { echo "FAIL: REQUIRES $need > core $have"; exit 1; }
echo "requires: core >= $need (core is $have)"
