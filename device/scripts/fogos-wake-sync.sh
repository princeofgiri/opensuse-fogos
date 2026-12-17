#!/bin/sh
# Periodically let Waydroid/WhatsApp receive push notifications on RTC wake,
# then return to s2idle if the device is still unattended on battery.
set -eu

RESUMED_AT_FILE="/run/fogos-wake-sync/resumed_at"
MAX_RESUME_AGE_SEC=20
NET_WAIT_SEC=15
SYNC_HOLD_SEC=12

display_is_on() {
    for f in /sys/class/drm/card*-DSI-*/dpms; do
        [ -r "$f" ] || continue
        if [ "$(cat "$f" 2>/dev/null || true)" = "On" ]; then
            return 0
        fi
    done
    for f in /sys/class/backlight/*/bl_power; do
        [ -r "$f" ] || continue
        if [ "$(cat "$f" 2>/dev/null || true)" = "0" ]; then
            return 0
        fi
    done
    return 1
}

charger_is_online() {
    for f in /sys/class/power_supply/*/online; do
        [ -r "$f" ] || continue
        if [ "$(cat "$f" 2>/dev/null || true)" = "1" ]; then
            return 0
        fi
    done
    return 1
}

voice_call_active() {
    command -v mmcli >/dev/null 2>&1 || return 1
    mmcli -m any --voice-list-calls 2>/dev/null | grep -q "/org/freedesktop/ModemManager1/Call/"
}

resumed_recently() {
    [ -r "$RESUMED_AT_FILE" ] || return 1
    ts=$(cat "$RESUMED_AT_FILE" 2>/dev/null || echo 0)
    now=$(date +%s)
    case "$ts" in
        ''|*[!0-9]*) return 1 ;;
    esac
    age=$((now - ts))
    [ "$age" -ge 0 ] && [ "$age" -le "$MAX_RESUME_AGE_SEC" ]
}

should_abort_suspend() {
    display_is_on || charger_is_online || voice_call_active
}

# Only manage a brief sync window when we actually woke up from s2idle on battery.
if ! resumed_recently || should_abort_suspend; then
    exit 0
fi

waited=0
while [ "$waited" -lt "$NET_WAIT_SEC" ]; do
    state=$(nmcli -t -f STATE general 2>/dev/null || true)
    if [ "$state" = "connected" ]; then
        break
    fi
    if should_abort_suspend; then
        exit 0
    fi
    sleep 1
    waited=$((waited + 1))
done

# Give Waydroid / WhatsApp time to reconnect, pull messages, and fire desktop notifications.
hold=0
while [ "$hold" -lt "$SYNC_HOLD_SEC" ]; do
    if should_abort_suspend; then
        exit 0
    fi
    sleep 1
    hold=$((hold + 1))
done

if should_abort_suspend; then
    exit 0
fi

logger -t fogos-wake-sync "Sync window finished without user wakeup; returning to suspend"
exec systemctl suspend --no-block
